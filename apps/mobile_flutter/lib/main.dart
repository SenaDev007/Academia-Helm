import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'core/desktop/desktop_platform.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ⭐ 2026-12-15 — CRASH « PAGE GRISE » MODULE EXAMENS (évaluations, saisie
  //    des notes, validation, rattrapage) : intl exige initializeDateFormatting()
  //    AVANT toute utilisation de DateFormat(pattern, 'fr') — sans elle,
  //    UninitializedLocaleData.containsKey('fr') lève LocaleDataException
  //    (source intl 0.20.3 : seule 'en_US' possède un repli intégré). Le module
  //    Examens formate les dates des sessions/trimestres avec la locale 'fr'
  //    (exams_tab_evaluations _fmtDay, exams_shared GradingSessionCard,
  //    exams_tab_validation _SessionCard) → l'exception interrompait le build
  //    des onglets → écran gris (release). L'appel ci-dessous charge les
  //    symboles de TOUTES les locales, hors ligne, une fois pour toutes —
  //    la ligne 26 de connect_chat_view.dart (« intl sans locale initialisée
  //    lèverait LocaleDataException ») documentait déjà ce piège, contourné
  //    manuellement dans Connect : la racine est désormais corrigée pour
  //    toute l'application.
  await initializeDateFormatting();
  // ⭐ 2026-12-16 (retour promoteur : « on ne voit pas la barre d'état du
  //    téléphone — réseau, batterie — tout est blanc, quel que soit l'écran »)
  //    EDGE-TO-EDGE EXPLICITE. Depuis targetSdk 36 (Android 15+), le système
  //    FORCE l'affichage derrière les barres système : sans opt-in explicite,
  //    la zone de statut reste sur le fond de fenêtre BLANC avec des icônes
  //    CLAIRES (AnnotatedRegion des écrans navy) → invisibles. Les shells
  //    (école/enseignant/modules) padent déjà leurs en-têtes navy avec
  //    MediaQuery.padding.top en ATTENDANT exactement ce mode — l'activer
  //    rend la barre d'état lisible sur fond navy (icônes claires) ET sur
  //    fond blanc (icônes sombres du style par défaut ci-dessous). Desktop/
  //    Windows : SystemChrome est sans objet → gardé sous garde de plateforme.
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  // Style par défaut : fond clair → icônes de barre d'état sombres.
  // Les écrans à fond navy (splash, portail, promoteur) passent en
  // icônes claires via AnnotatedRegion local.
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Colors.white,
    systemNavigationBarIconBrightness: Brightness.dark,
    systemNavigationBarContrastEnforced: false,
  ));

  // ⭐ 2026-12-13 — Version Windows installable. Sur desktop, sqflite ne
  //    fournit pas d'implémentation native : on bascule sur SQLite via FFI
  //    (sqlite3.dll embarquée par sqlite3_flutter_libs au build Windows) —
  //    le moteur offline-first (cache/outbox/sync) reste inchangé.
  if (isDesktopPlatform) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  // Fenêtre Windows : titre brandé, taille d'accueil généreuse, taille
  // minimale au-delà de laquelle le shell desktop reste utilisable,
  // centrée au premier lancement.
  if (!kIsWeb && Platform.isWindows) {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1440, 900),
        minimumSize: Size(1000, 680),
        center: true,
        title: 'Academia Helm',
        backgroundColor: const Color(0xFFF7F9FC), // HelmPalette.cloud
        titleBarStyle: TitleBarStyle.normal,
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }

  runApp(const ProviderScope(child: AcademiaHelmApp()));
}
