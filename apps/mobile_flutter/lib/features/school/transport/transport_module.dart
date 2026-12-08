import 'package:flutter/material.dart';

import '../compl/compl_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Transport — réplique du cœur de `TransportModulePage.tsx` (web) :
// KPIs exacts (Chauffeurs, Itinéraires, Véhicules, actifs, incidents ouverts)
// + onglets Véhicules / Personnel / Itinéraires / Élèves / Planning /
// Suivi Trajets / Présences / Incidents / Maintenance / Paiements.
// ═══════════════════════════════════════════════════════════════════════════

class TransportModuleScreen extends StatelessWidget {
  const TransportModuleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ComplModuleScreen(
      title: 'Transport Scolaire',
      subtitle: 'Flotte, itinéraires, affectations et suivi des trajets',
      statsModule: 'transport',
      kpis: <({String key, String label})>[
        (key: 'driversCount', label: 'Chauffeurs'),
        (key: 'activeDrivers', label: 'Chauffeurs actifs'),
        (key: 'totalRoutes', label: 'Itinéraires'),
        (key: 'activeRoutes', label: 'Itinéraires actifs'),
        (key: 'totalVehicles', label: 'Véhicules'),
        (key: 'activeVehicles', label: 'Véhicules actifs'),
        (key: 'openIncidents', label: 'Incidents ouverts'),
      ],
      tabs: <({String id, String label, String resource})>[
        (id: 'dashboard', label: 'Tableau de bord', resource: ''),
        (id: 'vehicles', label: 'Véhicules', resource: 'transport/vehicles'),
        (id: 'drivers', label: 'Personnel', resource: 'transport/drivers'),
        (id: 'routes', label: 'Itinéraires', resource: 'transport/routes'),
        (id: 'students', label: 'Élèves', resource: 'transport/assignments'),
        (id: 'schedules', label: 'Planning', resource: 'transport/schedules'),
        (id: 'trips', label: 'Suivi Trajets', resource: 'transport/trips'),
        (id: 'attendance', label: 'Présences', resource: 'transport/attendances'),
        (id: 'incidents', label: 'Incidents', resource: 'transport/incidents'),
        (id: 'maintenance', label: 'Maintenance', resource: 'transport/maintenance'),
        (id: 'payments', label: 'Paiements', resource: 'transport/payments'),
      ],
    );
  }
}
