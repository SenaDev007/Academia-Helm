import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import 'finance_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Navigation croisée inter-modules — « Régime & Finance »
//
// Équivalent mobile du `router.push('/app/finance/accounts?studentId=…')`
// du web (bouton DollarSign des lignes d'inscription) : ouvre le module
// Finances & Économat sur l'onglet « Comptes élèves » avec le compte de
// l'élève pré-sélectionné (détail + transactions + encaissement).
//
// Page pleine (avec AppBar retour) poussée au-dessus du shell — la sélection
// du module courant du shell reste inchangée, un retour ramène à Élèves.
// ═══════════════════════════════════════════════════════════════════════════

class FinanceAccountsFocusPage extends ConsumerWidget {
  const FinanceAccountsFocusPage({super.key, required this.studentId});

  final String studentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: HelmPalette.cloud,
      appBar: AppBar(
        backgroundColor: HelmPalette.navySite,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text('Régime & Finance',
            style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: Colors.white)),
        actions: <Widget>[
          const Padding(
            padding: EdgeInsets.only(right: 14),
            child: Center(
              child: Text('Comptes élèves',
                  style: TextStyle(
                      fontSize: 10.5, color: Color(0xFFB8C7E6))),
            ),
          ),
        ],
      ),
      body: FinanceModuleScreen(
        initialTab: 'accounts',
        presetStudentId: studentId,
      ),
    );
  }
}
