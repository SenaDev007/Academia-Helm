import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
// Bannière de mise à jour : widgets Material (Material, FilledButton,
// TextButton, Icons, Colors, LinearProgressIndicator…) — material.dart
// ré-exporte la totalité de widgets.dart, aucun conflit.
import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';

import 'windows_update_service.dart';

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
///   - desktop (Windows) : ⭐ 2026-12-14 — canal « flutter » dédié
///     ([WindowsUpdateController]) : manifeste
///     releases.academiahelm.com/desktop/flutter/…/latest.json publié par
///     windows/build_installer.ps1 à chaque mise à jour, notification in-app
///     (bannière AppUpdateBannerHost), téléchargement du setup + installation
///     silencieuse Inno Setup — miroir du flux Android.
/// ============================================================================
class AppUpdateService {
  AppUpdateService._();

  /// Intervalle minimal entre deux interrogations du Play Store.
  static const Duration _minIntervalBetweenChecks = Duration(hours: 1);

  static DateTime? _lastCheck;
  static bool _flexibleUpdateStarted = false;
  static bool _flexibleUpdateDownloaded = false;
  static Completer<void>? _downloadCompleter;

  /// Vérifie le Play Store (Android) ou le canal « flutter » (Windows) et
  /// déclenche le mécanisme approprié. Aucun effet de bord visible : ---
  /// l'utilisateur continue à travailler pendant le téléchargement.
  static Future<void> checkAndStartUpdate() async {
    if (kIsWeb) return;
    // ⭐ Windows : check du manifeste dédié (notification in-app + setup).
    if (Platform.isWindows) {
      await WindowsUpdateController.instance.checkForUpdate();
      return;
    }
    if (!Platform.isAndroid) return;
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

/// ============================================================================
/// BANDEAU DE MISE À JOUR WINDOWS — hôte UI (monté SOUS MaterialApp par
/// builder:) — ⭐ 2026-12-14.
///
/// Écoute [WindowsUpdateController] :
///   • disponible → bandeau « Nouvelle version disponible » avec
///     Télécharger / Plus tard (une fois par session) ;
///   • téléchargement → progression affichée en continu ;
///   • téléchargé → « Installer et redémarrer » (setup Inno Setup silencieux,
///     fermeture propre + relance) ;
///   • échec → message discret + nouvelle tentative au prochain cycle.
/// ============================================================================
class AppUpdateBannerHost extends StatefulWidget {
  const AppUpdateBannerHost({super.key, required this.child});

  final Widget child;

  @override
  State<AppUpdateBannerHost> createState() => _AppUpdateBannerHostState();
}

class _AppUpdateBannerHostState extends State<AppUpdateBannerHost> {
  final WindowsUpdateController _ctl = WindowsUpdateController.instance;

  @override
  void initState() {
    super.initState();
    _ctl.addListener(_onChange);
    _ctl.availabilityEvent.addListener(_onChange);
  }

  @override
  void dispose() {
    _ctl.removeListener(_onChange);
    _ctl.availabilityEvent.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final WindowsUpdateState s = _ctl.state;
    final bool showAvailable = s.phase == WindowsUpdatePhase.available &&
        !_ctl.bannerDismissed;
    final bool showProgress = s.phase == WindowsUpdatePhase.downloading ||
        s.phase == WindowsUpdatePhase.downloaded ||
        s.phase == WindowsUpdatePhase.installing ||
        s.phase == WindowsUpdatePhase.failed;
    if (!showAvailable && !showProgress) return widget.child;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: <Widget>[
          Material(
            color: s.phase == WindowsUpdatePhase.failed
                ? const Color(0xFFB91C1C)
                : HelmUpdateColors.navy,
            elevation: 6,
            child: SafeArea(
              bottom: false,
              child: _BannerContent(controller: _ctl, state: s),
            ),
          ),
          Expanded(child: widget.child),
        ],
      ),
    );
  }
}

class HelmUpdateColors {
  static const Color navy = Color(0xFF111E5B);
  static const Color emerald = Color(0xFF0E9F6E);
}

class _BannerContent extends StatelessWidget {
  const _BannerContent({required this.controller, required this.state});

  final WindowsUpdateController controller;
  final WindowsUpdateState state;

  @override
  Widget build(BuildContext context) {
    final WindowsUpdateManifest? m = state.manifest;
    switch (state.phase) {
      case WindowsUpdatePhase.available:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: <Widget>[
              const Icon(Icons.system_update_outlined,
                  color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Nouvelle version ${m?.version ?? ''} disponible — '
                  'téléchargez-la pour rester à jour.',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: () => controller.dismissBanner(),
                child: const Text('Plus tard',
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
              ),
              FilledButton.icon(
                onPressed: () => controller.download(),
                icon: const Icon(Icons.download_outlined, size: 16),
                label: const Text('Télécharger',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                style: FilledButton.styleFrom(
                  backgroundColor: HelmUpdateColors.emerald,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
              ),
            ],
          ),
        );
      case WindowsUpdatePhase.downloading:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: <Widget>[
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text('Téléchargement de la mise à jour…',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: state.progress <= 0 ? null : state.progress,
                        backgroundColor: Colors.white24,
                        minHeight: 5,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                            HelmUpdateColors.emerald),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text('${(state.progress * 100).toStringAsFixed(0)} %',
                  style: const TextStyle(
                      color: Colors.white, fontSize: 12,
                      fontWeight: FontWeight.w800)),
            ],
          ),
        );
      case WindowsUpdatePhase.downloaded:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: <Widget>[
              const Icon(Icons.check_circle_outline,
                  color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Version ${m?.version ?? ''} prête — l\u2019application sera '
                  'fermée puis relancée après l\u2019installation.',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700),
                ),
              ),
              FilledButton.icon(
                onPressed: () => controller.install(),
                icon: const Icon(Icons.install_desktop_outlined, size: 16),
                label: const Text('Installer et redémarrer',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                style: FilledButton.styleFrom(
                  backgroundColor: HelmUpdateColors.emerald,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
              ),
            ],
          ),
        );
      case WindowsUpdatePhase.installing:
        return const Padding(
          padding: EdgeInsets.all(14),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white),
              ),
              SizedBox(width: 10),
              Text('Installation en cours — l\u2019application va redémarrer…',
                  style: TextStyle(color: Colors.white, fontSize: 12.5)),
            ],
          ),
        );
      case WindowsUpdatePhase.failed:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: <Widget>[
              const Icon(Icons.error_outline, color: Colors.white, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Mise à jour impossible : ${state.error ?? 'erreur'} '
                  '(nouvelle tentative automatique plus tard).',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: () => controller.dismissBanner(),
                child: const Text('Fermer',
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
              ),
            ],
          ),
        );
      case WindowsUpdatePhase.idle:
        return const SizedBox.shrink();
    }
  }
}
