import 'package:flutter/material.dart';

import '../../core/auth/role_portal_map.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';

/// Écran « module en cours de portage » — affiché pour chaque module du
/// shell école tant que sa réplication module par module n'est pas livrée.
/// Garde l'identité visuelle du module (icône, accent, route web d'origine).
class ModulePlaceholder extends StatelessWidget {
  const ModulePlaceholder({super.key, required this.module, this.accent});

  final SchoolModule module;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final Color c = accent ?? HelmPalette.navy700;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          FadeSlideIn(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
                boxShadow: HelmPalette.cardShadow,
              ),
              child: Column(
                children: <Widget>[
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(15),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[c.withValues(alpha: 0.18), c.withValues(alpha: 0.08)],
                      ),
                    ),
                    child: Icon(module.icon, size: 26, color: c),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    module.label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: HelmPalette.gold500.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                      border:
                          Border.all(color: HelmPalette.gold500.withValues(alpha: 0.35)),
                    ),
                    child: const Text(
                      'Bientôt disponible sur mobile',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF9A6E00),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Ce module suit le calendrier de portage Flutter : les '
                    'fonctionnalités seront répliquées onglet par onglet, en '
                    'conformité stricte avec la version web (référence unique).',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          HelmCard(
            child: Row(
              children: <Widget>[
                const Icon(Icons.info_outline,
                    size: 18, color: HelmPalette.navy700),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Module d\'origine (web)',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        module.route,
                        style: const TextStyle(
                          fontSize: 12,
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
      ),
    );
  }
}
