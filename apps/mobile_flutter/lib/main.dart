import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'core/desktop/desktop_platform.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Style par défaut : fond clair → icônes de barre d'état sombres.
  // Les écrans à fond navy (splash, portail, promoteur) passent en
  // icônes claires via AnnotatedRegion local.
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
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
