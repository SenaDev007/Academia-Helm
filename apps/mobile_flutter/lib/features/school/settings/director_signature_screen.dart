import 'package:flutter/material.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'settings_shared.dart';
import 'settings_tabs_business.dart';

// ═══════════════════════════════════════════════════════════════════════════
// MODULE PARAMÈTRES DU DIRECTEUR — SIGNATURE UNIQUEMENT (2026-12-18)
// ═══════════════════════════════════════════════════════════════════════════
// ⭐ Retour promoteur : le module « Paramètres » du portail directeur n'est
// PAS le paramétrage de l'application (réservé au promoteur). Comme dans
// l'UI des enseignants, c'est le module où le directeur APPOSE SA SIGNATURE,
// récupérée automatiquement pour les bulletins et autres documents officiels
// des niveaux qui lui sont affectés (RH → Administration).
//
// Route mobile : /app/director/settings → DirectorSignatureModuleScreen.
// Parité web : /app/director/settings → DirectorSignatureSettings.
// ═══════════════════════════════════════════════════════════════════════════

class DirectorSignatureModuleScreen extends StatelessWidget {
  const DirectorSignatureModuleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: <Widget>[
        // ── En-tête du module (miroir web /app/director/settings) ──
        Row(
          children: <Widget>[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xFFEEF2FF),
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.draw_outlined,
                  size: 20, color: Color(0xFF4F46E5)),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Ma signature de directeur',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                  Text(
                    'Apposée automatiquement sur les bulletins et documents '
                    'officiels des niveaux dirigés.',
                    style: TextStyle(
                        fontSize: 11, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const SettingsNotice(
          text:
              'Dessinez votre signature UNE FOIS : elle est récupérée '
              'automatiquement pour les bulletins et autres documents nécessaires '
              'des élèves des niveaux qui vous sont AFFECTÉS dans le module RH → '
              'onglet Administration — sans déborder sur les niveaux dirigés par '
              'd\u2019autres directeurs.',
        ),
        const SizedBox(height: 12),
        const DirectorSignatureSection(hideWhenNotAllowed: false),
      ],
    );
  }
}
