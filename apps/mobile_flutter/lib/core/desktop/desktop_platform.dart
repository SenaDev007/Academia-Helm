import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

/// ⭐ 2026-12-13 — Version Windows installable : détection desktop.
///
/// L'app est née mobile (Android) ; le shell desktop n'entre en jeu que sur
/// les plateformes de bureau ET quand la fenêtre est assez large pour
/// accueillir la sidebar — en dessous, on garde l'expérience mobile
/// (NavigationBar), y compris dans une fenêtre Windows réduite.
///
/// Conventions : `isDesktopPlatform` pour les réglages once-per-process
/// (fenêtre, SQLite FFI, scrollbar), `isDesktopWindow(context)` pour les
/// décisions de layout par écran.

/// Plateforme de bureau (Windows / macOS / Linux) — faux sur le web.
bool get isDesktopPlatform =>
    !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// Largeur minimale (px de contenu) pour afficher la sidebar desktop.
const double kDesktopSidebarMinWidth = 720;

/// Desktop + fenêtre suffisamment large → shell à sidebar.
bool isDesktopWindow(BuildContext context) =>
    isDesktopPlatform &&
    MediaQuery.sizeOf(context).width >= kDesktopSidebarMinWidth;
