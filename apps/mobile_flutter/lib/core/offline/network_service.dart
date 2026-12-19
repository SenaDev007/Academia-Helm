import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// ═══════════════════════════════════════════════════════════════════════════
// NETWORK SERVICE — miroir Flutter de `network-detection.service.ts` (web).
//
// Détection du vrai état de connexion :
//   • connectivity_plus → état radio (wifi/mobile/ethernet/none) ;
//   • ping serveur périodique → le wifi « connecté » sans internet réel
//     (captive portal, data épuisée) est traité comme OFFLINE — même
//     philosophie que le web (navigator.onLine + ping périodique).
//   • listeners notifiés à chaque changement (auto-sync au retour du réseau).
// ═══════════════════════════════════════════════════════════════════════════

/// État de connexion exposé à l'UI et au SyncService.
enum NetworkStatus { online, offline, checking }

class NetworkService {
  NetworkService();

  /// ⭐ Dernier statut connu, lisible PARTOUT sans Riverpod ni stream
  ///    (ApiClient : court-circuit offline instantané — lectures servies
  ///    du cache et écritures mises en file SANS attendre un timeout de
  ///    30 s, miroir offlineFetch/offlineMutation web qui testent
  ///    `networkDetectionService.isConnected()` avant tout appel réseau).
  static NetworkStatus lastKnownStatus = NetworkStatus.checking;

  /// ⭐ 2026-12-20 — RADIO ACTIVE ? Le ping (HEAD /api/health, 8 s) peut
  ///    échouer sur un réseau pourtant fonctionnel (captive portal capricieux,
  ///    DNS lent, HEAD bloqué par le CDN…) : dans ce cas l'app reste marquée
  ///    « offline » mais la requête DOIT quand même être tentée quand une
  ///    copie locale n'existe pas — sinon des écrans SANS cache ni cascade
  ///    d'entités (ex. périmètre de signature /hr/director-signature)
  ///    affichent « le serveur n'a pas répondu » pour toujours alors que le
  ///    réseau marche. Parité web : `navigator.onLine` (= radio) pilote
  ///    offlineFetch, pas le ping. Mis à jour par _evaluate().
  static bool radioOn = true;

  final Connectivity _connectivity = Connectivity();
  final StreamController<NetworkStatus> _controller =
      StreamController<NetworkStatus>.broadcast();

  NetworkStatus _status = NetworkStatus.checking;
  Timer? _pingTimer;
  bool _pinging = false;
  bool _started = false;

  /// Hôte de ping (HEAD léger sur le health-check de l'API — même rôle que
  /// le ping web). Le statut HTTP exact importe peu : une réponse HTTP
  /// signifie que le serveur est joignable.
  static const String _pingHost = 'https://api.academiahelm.com/api/health';
  static const Duration _pingInterval = Duration(seconds: 30);
  static const Duration _pingTimeout = Duration(seconds: 8);

  NetworkStatus get status => _status;
  bool get isOnline => _status == NetworkStatus.online;
  Stream<NetworkStatus> get stream => _controller.stream;

  /// Démarre l'écoute (connectivity + ping périodique) — idempotent.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _connectivity.onConnectivityChanged
        .listen((_) => _evaluate(), onError: (Object _) => _setStatus(NetworkStatus.checking));
    await _evaluate();
    _pingTimer = Timer.periodic(_pingInterval, (_) => _evaluate());
  }

  void dispose() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _controller.close();
    _started = false;
  }

  /// Réévalue l'état (utilisée aussi avant chaque cycle de sync).
  Future<void> refresh() => _evaluate();

  Future<void> _evaluate() async {
    try {
      final List<ConnectivityResult> results = await _connectivity.checkConnectivity();
      final bool radio = results.any((ConnectivityResult r) =>
          r == ConnectivityResult.wifi ||
          r == ConnectivityResult.mobile ||
          r == ConnectivityResult.ethernet ||
          r == ConnectivityResult.vpn);
      NetworkService.radioOn = radio; // visible partout même pendant le ping
      if (!radio) {
        _setStatus(NetworkStatus.offline);
        return;
      }
      // Radio active → vérifier la joignabilité réelle du serveur.
      final bool reachable = await _pingServer();
      _setStatus(reachable ? NetworkStatus.online : NetworkStatus.offline);
    } catch (_) {
      NetworkService.radioOn = true; // indéterminé → ne pas bloquer
      _setStatus(NetworkStatus.checking);
    }
  }

  Future<bool> _pingServer() async {
    if (_pinging) return _status == NetworkStatus.online;
    _pinging = true;
    try {
      final HttpClient client = HttpClient()
        ..connectionTimeout = _pingTimeout;
      try {
        final HttpClientRequest request =
            await client.headUrl(Uri.parse(_pingHost));
        final HttpClientResponse response = await request.close().timeout(_pingTimeout);
        await response.drain<void>();
        return response.statusCode > 0 && response.statusCode < 600;
      } finally {
        client.close(force: true);
      }
    } catch (_) {
      // HEAD échoué : essai socket direct sur 443 (captive portals bloquent
      // parfois HEAD mais laconicité du ping reste prioritaire).
      try {
        final Socket socket = await Socket.connect('api.academiahelm.com', 443)
            .timeout(_pingTimeout);
        socket.destroy();
        return true;
      } catch (_) {
        return false;
      }
    } finally {
      _pinging = false;
    }
  }

  void _setStatus(NetworkStatus next) {
    if (next == _status) return;
    _status = next;
    NetworkService.lastKnownStatus = next;
    if (!_controller.isClosed) _controller.add(next);
  }
}

// ── Providers Riverpod ──────────────────────────────────────────────────────

/// Instance globale du service réseau (initialisée au boot de l'app).
final Provider<NetworkService> networkServiceProvider = Provider<NetworkService>((Ref ref) {
  final NetworkService service = NetworkService();
  service.start();
  ref.onDispose(service.dispose);
  return service;
});

/// État réactif pour l'UI (bandeau offline, pastille sync).
final StreamProvider<NetworkStatus> networkStatusProvider =
    StreamProvider<NetworkStatus>((Ref ref) {
  return ref.watch(networkServiceProvider).stream;
});
