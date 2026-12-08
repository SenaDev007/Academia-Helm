import 'package:flutter/material.dart';

import '../compl/compl_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
// EduCast — réplique du cœur de `EduCastModulePage.tsx` (web) :
// médiathèque (contenus par type), favoris, playlists. Les vues d'écriture
// (Studio de publication, modération, monétisation) restent sur le web.
// ═══════════════════════════════════════════════════════════════════════════

class EduCastModuleScreen extends StatelessWidget {
  const EduCastModuleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ComplModuleScreen(
      title: 'EduCast',
      subtitle: 'Vidéos, podcasts, webinaires et capsules de révision',
      statsModule: 'educast',
      kpis: <({String key, String label})>[
        (key: 'totalContents', label: 'Contenus'),
        (key: 'totalViews', label: 'Vues'),
        (key: 'subscribers', label: 'Abonnés'),
        (key: 'channels', label: 'Canaux'),
      ],
      tabs: <({String id, String label, String resource})>[
        (id: 'dashboard', label: 'Accueil', resource: ''),
        (id: 'videos', label: 'Vidéos', resource: 'educast/contents'),
        (id: 'podcasts', label: 'Podcasts', resource: 'educast/podcasts'),
        (id: 'webinars', label: 'Webinaires', resource: 'educast/webinars'),
        (id: 'capsules', label: 'Capsules de Révision', resource: 'educast/capsules'),
        (id: 'playlists', label: 'Playlists', resource: 'educast/playlists'),
        (id: 'watchlater', label: 'À voir plus tard', resource: 'educast/favorites'),
      ],
    );
  }
}
