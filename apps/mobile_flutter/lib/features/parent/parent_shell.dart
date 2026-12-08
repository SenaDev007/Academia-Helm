import 'package:flutter/material.dart';

import '../../shared/widgets/module_list_shell.dart';
import '../../core/theme/helm_palette.dart';

/// Portail Parent / Élève — navigation transposée de `/app/parent`
/// (`PARENT_MODULES`, labels exacts, accent émeraude comme le web).
class ParentShell extends StatelessWidget {
  const ParentShell({super.key});

  @override
  Widget build(BuildContext context) {
    return const ModuleListShell(
      portalTitle: 'Espace Parent / Élève',
      subtitle: 'Suivi & communication',
      accent: HelmPalette.emerald,
      modules: <SimpleModule>[
        SimpleModule('Tableau de bord', Icons.dashboard),
        SimpleModule('Mes Enfants', Icons.groups),
        SimpleModule('Emploi du Temps', Icons.calendar_month),
        SimpleModule('Travaux & Suivi', Icons.content_paste),
        SimpleModule('Cahier journal', Icons.menu_book),
        SimpleModule('Présences', Icons.event_available),
        SimpleModule('Paiements', Icons.credit_card),
        SimpleModule('Notes et Bulletins', Icons.description_outlined),
        SimpleModule('Messages', Icons.chat_bubble_outline),
        SimpleModule('Documents', Icons.folder_outlined),
      ],
    );
  }
}
