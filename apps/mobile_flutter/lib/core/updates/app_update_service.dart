import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:in_app_update/in_app_update.dart';

/// ============================================================================
/// APP UPDATE SERVICE — Mises à jour SILENCIEUSES via Google Play (Android)
/// ============================================================================
///
/// Retour promoteur (2026-12) : « automatiser l'actualisation de
/// l'application à une certaine fréquence, sans que l'utilisateur ne sache,
/// sans le déconnecter ni bouleverser son travail » — équivalent mobile de
/// l'auto-refresh web (AppVersionAutoRefresh + safe-reload).
///
/// Mécanisme officiel Google : In-App Updates, MODE FLEXIBLE —
///   1. Au démarrage et à chaque retour au premier plan (throttle 1 h) :
///      [InAppUpdate.checkForUpdate] → une nouvelle version Play Store
///      disponible ?
///   2. Si oui : [InAppUpdate.startFlexibleUpdate] télécharge la nouvelle
///      version EN ARRIÈRE-PLAN (notification de progression Play, dernier
///      mégas puis installation) — l'utilisateur CONTINUE à travailler sans
///      interruption.
///   3. Au retour au premier plan suivant, si le paquet est téléchargé :
///      [InAppUpdate.completeFlexibleUpdate] → brève relance Play → l'app
///      redémarre dans la nouvelle version. Le travail en cours est
///      préservé (app offline-first : cache SQLite + outbox rejoués au
///      redémarrage).
///
/// Résilience :
///   - builds APK hors Play Store (releases.academiahelm.com) : l'API Play
///     est absente → chaque appel lève → attrapé silencieusement ;
///   - iOS : pas d'API équivalente (l'App Store met à jour seul) → no-op ;
///   - desktop (Windows) : hors périmètre, updater Tauri dédié (apps/desktop).
/// ============================================================================
class AppUpdateService {
  AppUpdateService._();

  /// Intervalle minimal entre deux interrogations du Play Store.
  static const Duration _minIntervalBetweenChecks = Duration(hours: 1);

  static DateTime? _lastCheck;
  static bool _flexibleUpdateStarted = false;
  static bool _flexibleUpdateDownloaded = false;
  static Completer<void>? _downloadCompleter;

  /// Vérifie le Play Store et démarre un téléchargement flexible si une
  /// version plus récente est disponible. Aucun effet de bord visible :
  /// l'utilisateur continue à travailler pendant le téléchargement.
  static Future<void> checkAndStartUpdate() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final now = DateTime.now();
      final last = _lastCheck;
      if (last != null && now.difference(last) < _minIntervalBetweenChecks) {
        return;
      }
      _lastCheck = now;

      final AppUpdateInfo info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability != UpdateAvailability.updateAvailable) {
        return;
      }
      // Respect des règles de disponibilité Play (déploiement progressif,
      // zones) — on ne force jamais le mode immédiat côté app.
      if (!info.flexibleUpdateAllowed) {
        debugPrint('[AppUpdateService] update disponible mais mode flexible '
            'non permis (mode immédiat laissé à la discrétion Play) — ignoré');
        return;
      }
      if (_flexibleUpdateStarted || _flexibleUpdateDownloaded) return;

      debugPrint('[AppUpdateService] nouvelle version détectée — '
          'téléchargement flexible en arrière-plan');
      _flexibleUpdateStarted = true;
      _downloadCompleter = Completer<void>();
      InAppUpdate.startFlexibleUpdate().then((_) {
        debugPrint('[AppUpdateService] téléchargement terminé — installation '
            'au prochain retour au premier plan');
        _flexibleUpdateDownloaded = true;
        final completer = _downloadCompleter;
        if (completer != null && !completer.isCompleted) completer.complete();
      }).catchError((Object e) {
        debugPrint('[AppUpdateService] téléchargement flexible échoué : $e '
            '(nouvelle tentative au prochain cycle)');
        _flexibleUpdateStarted = false;
        final completer = _downloadCompleter;
        if (completer != null && !completer.isCompleted) completer.complete();
        // ⭐ Le futur chaîné est Future<void> (callback .then void) : le
        //    handler doit retourner FutureOr<Null>, pas AppUpdateResult —
        //    la valeur de retour n'est de toute façon jamais consommée
        //    (appel fire-and-forget via unawaited()).
        return null;
      });
    } catch (e) {
      // Build APK hors Play Store / appareil sans Google Play / zone
      // restreinte : l'API lève → silencieux, le canal APK
      // (releases.academiahelm.com) reste le chemin de mise à jour.
      debugPrint('[AppUpdateService] check Play indisponible ici : $e');
    }
  }

  /// Au retour au premier plan : si la nouvelle version est TÉLÉCHARGÉE,
  /// l'installer (brève relance Play puis redémarrage dans la nouvelle
  /// version). Ne bloque jamais l'ouverture : si le téléchargement n'est pas
  /// fini, on repart et on retentera au prochain resume.
  static Future<void> applyDownloadedUpdateIfReady() async {
    if (kIsWeb || !Platform.isAndroid) return;
    if (!_flexibleUpdateDownloaded) return;
    try {
      debugPrint('[AppUpdateService] installation de la version téléchargée '
          '(relance brève, travail préservé par le mode offline-first)');
      await InAppUpdate.completeFlexibleUpdate();
    } catch (e) {
      debugPrint('[AppUpdateService] installation reportée : $e '
          '(nouvelle tentative au prochain resume)');
    }
  }
}

/// ============================================================================
/// OBSERVATEUR DE CYCLE DE VIE — câble AppUpdateService à l'app Flutter
/// ============================================================================
///
/// Widget invisible à monter UNE FOIS au-dessus de MaterialApp :
///   - initState  → premier check (throttle 1 h) ;
///   - resumed    → nouveau check (throttle) + installation si déjà
///     téléchargée ;
///   - les autres états (inactive/paused/detached/hidden) : aucune action —
///     on n'installe JAMAIS pendant que l'utilisateur a l'application sous
///     les yeux.
class AppUpdateLifecycleObserver extends StatefulWidget {
  const AppUpdateLifecycleObserver({super.key, required this.child});

  final Widget child;

  @override
  State<AppUpdateLifecycleObserver> createState() =>
      _AppUpdateLifecycleObserverState();
}

class _AppUpdateLifecycleObserverState
    extends State<AppUpdateLifecycleObserver> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Premier check au démarrage (throttle interne : au plus 1×/h).
    unawaited(AppUpdateService.checkAndStartUpdate());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Nouvelle vérification (throttle 1 h) puis, si un paquet est prêt,
      // installation — c'est LE moment sûr : retour utilisateur, pause
      // naturelle, données offline-first déjà persistées.
      unawaited(AppUpdateService.checkAndStartUpdate());
      unawaited(AppUpdateService.applyDownloadedUpdateIfReady());
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
