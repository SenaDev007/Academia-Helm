import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-14 — MISE À JOUR WINDOWS (canal « flutter ») — demande
// promoteur : « setup installable généré dynamiquement à chaque mise à jour
// + notification in-app + téléchargement depuis l'app ».
//
// Chaîne complète (miroir du mécanisme Android AppUpdateService) :
//   1. MANIFESTE — le build Windows (windows/build_installer.ps1) publie à
//      chaque nouvelle version un manifeste JSON sur
//      https://releases.academiahelm.com/desktop/flutter/x86_64/latest.json
//      {version, build, url, sha256, size, pubDate, notes} — servie par le
//      site (apps/web-app/public, rewrites next.config.js, cache no-store).
//   2. CHECK — au démarrage + à chaque retour au premier plan (throttle
//      1 h, miroir Play) : version du manifeste > version installée
//      (PackageInfo) → état « disponible » exposé au UI.
//   3. NOTIFICATION IN-APP — AppUpdateBannerHost (lib/app.dart) écoute ce
//      contrôleur et propose « Télécharger la mise à jour ».
//   4. TÉLÉCHARGEMENT — setup.exe dans le dossier temporaire, progression
//      émise en continu (l'utilisateur peut continuer à travailler).
//   5. INSTALLATION — vérification SHA-256 du manifeste, puis lancement du
//      setup Inno Setup en /SILENT (GUID AppId stable → mise à jour en
//      place) avec fermeture/redémarrage propres de l'application.
//
// Résilience : échec réseau/manifeste silencieux (nouvelle tentative au
// prochain cycle), jamais bloquant — même contrat qu'Android.
// ═══════════════════════════════════════════════════════════════════════════

/// Manifeste du canal Flutter Windows (windows/installer/latest-flutter.json).
class WindowsUpdateManifest {
  final String version; // x.y.z (sans le +build)
  final int build;
  final String url; // setup.exe absolu
  final String sha256; // hex minuscule
  final int sizeBytes;
  final String pubDate;
  final String notes;

  const WindowsUpdateManifest({
    required this.version,
    required this.build,
    required this.url,
    required this.sha256,
    required this.sizeBytes,
    required this.pubDate,
    required this.notes,
  });

  factory WindowsUpdateManifest.fromJson(Map<String, dynamic> j) {
    int intOf(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    return WindowsUpdateManifest(
      version: '${j['version'] ?? ''}',
      build: intOf(j['build']),
      url: '${j['url'] ?? ''}',
      sha256: '${j['sha256'] ?? ''}'.toLowerCase(),
      sizeBytes: intOf(j['sizeBytes'] ?? j['size_bytes']),
      pubDate: '${j['pubDate'] ?? j['pub_date'] ?? ''}',
      notes: '${j['notes'] ?? ''}',
    );
  }
}

/// États de la mise à jour Windows (exposés au UI via [WindowsUpdateController]).
enum WindowsUpdatePhase { idle, available, downloading, downloaded, installing, failed }

class WindowsUpdateState {
  final WindowsUpdatePhase phase;
  final WindowsUpdateManifest? manifest;
  final double progress; // 0..1 en téléchargement
  final String? error;

  const WindowsUpdateState({
    this.phase = WindowsUpdatePhase.idle,
    this.manifest,
    this.progress = 0,
    this.error,
  });
}

/// Contrôleur global (notifiable) — écouté par le bandeau in-app.
class WindowsUpdateController extends ChangeNotifier {
  WindowsUpdateController._();
  static final WindowsUpdateController instance = WindowsUpdateController._();

  WindowsUpdateState _state = const WindowsUpdateState();
  WindowsUpdateState get state => _state;

  /// Notifié UNE FOIS par session quand une mise à jour devient disponible —
  /// le UI n'affiche la bannière qu'une fois (bouton « Plus tard » la
  /// masque jusqu'à la prochaine session).
  final ValueNotifier<int> availabilityEvent = ValueNotifier<int>(0);

  bool _bannerDismissed = false;
  bool get bannerDismissed => _bannerDismissed;
  void dismissBanner() {
    _bannerDismissed = true;
    notifyListeners();
  }

  void _set(WindowsUpdateState s) {
    _state = s;
    notifyListeners();
  }

  /// Intervalle minimal entre deux interrogations du manifeste (miroir Play).
  static const Duration minIntervalBetweenChecks = Duration(hours: 1);
  static DateTime? _lastCheck;

  static const String manifestUrl =
      'https://releases.academiahelm.com/desktop/flutter/x86_64/latest.json';

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(minutes: 30),
    // ⭐ Manifeste toujours frais : pas de cache HTTP (next.config.js
    //    sert déjà no-store, on double par en-tête).
    headers: <String, dynamic>{'Cache-Control': 'no-cache'},
  ));

  /// GET manifeste + comparaison de version. Silencieux en cas d'échec.
  Future<void> checkForUpdate() async {
    if (!Platform.isWindows || kIsWeb) return;
    try {
      final DateTime now = DateTime.now();
      final DateTime? last = _lastCheck;
      if (last != null && now.difference(last) < minIntervalBetweenChecks) {
        return;
      }
      _lastCheck = now;

      final Response<dynamic> res =
          await _dio.get<dynamic>(manifestUrl);
      final dynamic d = res.data;
      if (d is! Map<String, dynamic>) return;
      final WindowsUpdateManifest manifest = WindowsUpdateManifest.fromJson(d);
      // ⭐ 2026-12-14 — Garde-fou canal : un manifeste SANS sha256 n'est pas
      //    un manifeste Flutter (format inconnu / placeholder / canal Tauri
      //    renvoyé par erreur). On ignore silencieusement : ne JAMAIS proposer
      //    une mise à jour dont l'intégrité ne peut pas être vérifiée.
      if (manifest.version.isEmpty ||
          manifest.url.isEmpty ||
          manifest.sha256.isEmpty) {
        return;
      }

      final PackageInfo info = await PackageInfo.fromPlatform();
      final int cmp = _compareVersions(info.version, manifest.version);
      debugPrint('[WindowsUpdate] installée ${info.version} '
          '+${info.buildNumber} · disponible ${manifest.version} '
          '+${manifest.build} → cmp=$cmp');
      if (cmp >= 0) {
        // À jour (ou plus récente localement) — rien à signaler.
        if (_state.phase != WindowsUpdatePhase.idle &&
            _state.phase != WindowsUpdatePhase.downloading &&
            _state.phase != WindowsUpdatePhase.downloaded) {
          _set(const WindowsUpdateState());
        }
        return;
      }
      if (_state.phase == WindowsUpdatePhase.idle ||
          _state.phase == WindowsUpdatePhase.failed) {
        _set(WindowsUpdateState(
          phase: WindowsUpdatePhase.available,
          manifest: manifest,
        ));
        availabilityEvent.value++;
      }
    } catch (e) {
      debugPrint('[WindowsUpdate] check indisponible : $e (silencieux)');
    }
  }

  /// Comparaison sémantique simple x.y.z (retour <0 si installée < dispo).
  int _compareVersions(String a, String b) {
    List<int> parts(String v) => v
        .split('.')
        .map((String s) => int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final List<int> pa = parts(a);
    final List<int> pb = parts(b);
    for (int i = 0; i < 3; i++) {
      final int x = i < pa.length ? pa[i] : 0;
      final int y = i < pb.length ? pb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }

  /// Téléchargement du setup avec progression (l'app reste utilisable).
  Future<void> download() async {
    final WindowsUpdateManifest? manifest = _state.manifest;
    if (manifest == null ||
        _state.phase == WindowsUpdatePhase.downloading ||
        _state.phase == WindowsUpdatePhase.downloaded) {
      return;
    }
    try {
      final Directory tmp = await getTemporaryDirectory();
      final String fileName = manifest.url.split('/').last.isEmpty
          ? 'academia-helm-setup.exe'
          : manifest.url.split('/').last;
      final String savePath =
          '${tmp.path}${Platform.pathSeparator}$fileName';
      _set(WindowsUpdateState(
        phase: WindowsUpdatePhase.downloading,
        manifest: manifest,
        progress: 0,
      ));
      await _dio.download(
        manifest.url,
        savePath,
        onReceiveProgress: (int received, int total) {
          if (total > 0) {
            _set(WindowsUpdateState(
              phase: WindowsUpdatePhase.downloading,
              manifest: manifest,
              progress: (received / total).clamp(0.0, 1.0),
            ));
          }
        },
      );
      // Vérification SHA-256 du manifeste (intégrité du canal).
      // ⭐ 2026-12-14 — stricte : sha256 absent = téléchargement rejeté
      //    (double sécurité avec le garde-fou du check, au cas où un
      //    manifeste incomplet serait arrivé jusqu'ici).
      final List<int> bytes = await File(savePath).readAsBytes();
      final String digest =
          crypto.sha256.convert(bytes).toString();
      if (manifest.sha256.isEmpty || digest != manifest.sha256) {
        throw 'Empreinte SHA-256 invalide (canal non fiable) — téléchargement rejeté.';
      }
      _set(WindowsUpdateState(
        phase: WindowsUpdatePhase.downloaded,
        manifest: manifest,
        progress: 1,
      ));
    } catch (e) {
      debugPrint('[WindowsUpdate] téléchargement échoué : $e');
      _set(WindowsUpdateState(
        phase: WindowsUpdatePhase.failed,
        manifest: manifest,
        error: '$e',
      ));
    }
  }

  /// Lancement du setup Inno Setup en silencieux : l'application est fermée
  /// proprement (données offline-first déjà persistées), l'installeur
  /// met à jour en place (GUID AppId stable) puis relance l'app.
  Future<void> install() async {
    if (!Platform.isWindows) return;
    final WindowsUpdateManifest? manifest = _state.manifest;
    if (manifest == null) return;
    final Directory tmp = await getTemporaryDirectory();
    final String fileName = manifest.url.split('/').last.isEmpty
        ? 'academia-helm-setup.exe'
        : manifest.url.split('/').last;
    final String exePath =
        '${tmp.path}${Platform.pathSeparator}$fileName';
    if (!File(exePath).existsSync()) {
      _set(WindowsUpdateState(
          phase: WindowsUpdatePhase.failed,
          manifest: manifest,
          error: 'Setup introuvable — retéléchargez.'));
      return;
    }
    _set(WindowsUpdateState(
        phase: WindowsUpdatePhase.installing, manifest: manifest));
    try {
      // /SILENT : assistant réduit · /CLOSEAPPLICATIONS+/RESTARTAPPLICATIONS :
      // fermeture propre + relance après mise à jour (contrat Inno Setup).
      await Process.start(exePath,
          <String>['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'],
          mode: ProcessStartMode.detached);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      exit(0);
    } catch (e) {
      _set(WindowsUpdateState(
          phase: WindowsUpdatePhase.failed,
          manifest: manifest,
          error: '$e'));
    }
  }
}
