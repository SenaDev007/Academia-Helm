import 'package:flutter/material.dart';

import '../compl/compl_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Bibliothèque — réplique du cœur de `LibraryModulePage.tsx` (web) :
// KPIs exacts (Total Livres, Lecteurs actifs, Emprunts actifs, Retards,
// Pertes, Valeur stock) + onglets Catalogue / Emprunts / Réservations /
// Lecteurs / Pénalités & Pertes / Inventaire / Ressources numériques.
// ═══════════════════════════════════════════════════════════════════════════

class LibraryModuleScreen extends StatelessWidget {
  const LibraryModuleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ComplModuleScreen(
      title: 'Bibliothèque',
      subtitle: 'Catalogue, emprunts, réservations et lecteurs',
      statsModule: 'library',
      kpis: <({String key, String label})>[
        (key: 'totalBooks', label: 'Total Livres'),
        (key: 'activeReaders', label: 'Lecteurs actifs'),
        (key: 'activeLoans', label: 'Emprunts actifs'),
        (key: 'overdueLoans', label: 'Retards'),
        (key: 'lostBooks', label: 'Pertes'),
        (key: 'activeReservations', label: 'Réservations actives'),
      ],
      tabs: <({String id, String label, String resource})>[
        (id: 'dashboard', label: 'Tableau de Bord', resource: ''),
        (id: 'catalog', label: 'Catalogue', resource: 'library/books'),
        (id: 'borrowings', label: 'Emprunts', resource: 'library/loans'),
        (id: 'returns', label: 'Retours', resource: 'library/returns'),
        (id: 'reservations', label: 'Réservations', resource: 'library/reservations'),
        (id: 'readers', label: 'Lecteurs', resource: 'library/readers'),
        (id: 'penalties', label: 'Pénalités & Pertes', resource: 'library/penalties'),
        (id: 'inventory', label: 'Inventaire', resource: 'library/inventory'),
        (id: 'digital', label: 'Ressources Numériques', resource: 'library/digital'),
      ],
    );
  }
}
