import 'package:flutter/material.dart';

import '../../shared/widgets/module_list_shell.dart';
import '../../core/theme/helm_palette.dart';

/// Back-office plateforme — sections principales de `/platform`
/// (mode plateforme de la sidebar Pilotage).
class PlatformShell extends StatelessWidget {
  const PlatformShell({super.key});

  @override
  Widget build(BuildContext context) {
    return const ModuleListShell(
      portalTitle: 'Back-Office Plateforme',
      subtitle: 'Academia Helm',
      accent: HelmPalette.gold600,
      showOfflineBanner: true,
      modules: <SimpleModule>[
        SimpleModule("Vue d'ensemble", Icons.dashboard),
        SimpleModule('Écoles / Tenants', Icons.apartment),
        SimpleModule('Abonnements & Plans', Icons.credit_card),
        SimpleModule('Facturation', Icons.pie_chart_outline),
        SimpleModule('Modules & Fonctions', Icons.bolt_outlined),
        SimpleModule('Utilisateurs plateforme', Icons.people_outline),
        SimpleModule('Rôles & Permissions', Icons.lock_outline),
        SimpleModule('Agrégation globale', Icons.bar_chart),
        SimpleModule('Support & Tickets', Icons.help_outline),
        SimpleModule('Monitoring', Icons.shield_outlined),
        SimpleModule('Audit & Logs', Icons.history),
        SimpleModule('Paramètres plateforme', Icons.settings_outlined),
      ],
    );
  }
}
