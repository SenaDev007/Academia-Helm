import 'package:flutter/material.dart';

import '../compl/compl_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Infirmerie — réplique du cœur de `InfirmaryModulePage.tsx` (web) :
// KPIs exacts (Passages, Médicaments dispensés, Alertes stock, Cas critiques,
// Allergies suivies) + onglets Dossiers Médicaux / Passages / Urgences /
// Pharmacie & Stocks / Allergies & Vigilance / Visites Médicales /
// Autorisations.
// ═══════════════════════════════════════════════════════════════════════════

class InfirmaryModuleScreen extends StatelessWidget {
  const InfirmaryModuleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ComplModuleScreen(
      title: 'Infirmerie',
      subtitle: 'Passages, urgences, pharmacie et vigilance médicale',
      statsModule: 'infirmary',
      kpis: <({String key, String label})>[
        (key: 'totalVisits', label: 'Passages'),
        (key: 'medicationsDispensed', label: 'Médicaments dispensés'),
        (key: 'lowStockAlerts', label: 'Alertes stock'),
        (key: 'criticalCases', label: 'Cas critiques'),
        (key: 'allergiesTracked', label: 'Allergies suivies'),
      ],
      tabs: <({String id, String label, String resource})>[
        (id: 'dashboard', label: 'Tableau de Bord', resource: ''),
        (id: 'visits', label: 'Passages Infirmerie', resource: 'infirmary/visits'),
        (id: 'emergencies', label: 'Urgences & Incidents', resource: 'infirmary/emergencies'),
        (id: 'pharmacy', label: 'Pharmacie & Stocks', resource: 'infirmary/stock'),
        (id: 'allergies', label: 'Allergies & Vigilance', resource: 'infirmary/vigilance'),
        (id: 'checkups', label: 'Visites Médicales', resource: 'infirmary/checkups'),
        (id: 'authorizations', label: 'Autorisations', resource: 'infirmary/authorizations'),
      ],
    );
  }
}
