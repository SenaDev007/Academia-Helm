import 'dart:async';

import 'package:flutter/services.dart';

/// Pont natif Android → Flutter pour les deep links `academiahelm://` —
/// retour du consentement Google OAuth depuis le navigateur système
/// (portail École, même flow que le web : Google + OTP email).
///
/// Le côté natif (MainActivity.kt) expose l'EventChannel `app/deeplink` :
///   – cold start : l'URL du launch intent est bufferisée puis transmise à
///     l'écoute ;
///   – app vivante (singleTask) : onNewIntent → émission immédiate.
class DeepLinkService {
  DeepLinkService._();

  static final DeepLinkService instance = DeepLinkService._();

  static const EventChannel _channel = EventChannel('app/deeplink');
  static const String scheme = 'academiahelm://';

  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  StreamSubscription<dynamic>? _sub;
  bool _started = false;

  /// URLs `academiahelm://` reçues du navigateur (google-callback).
  Stream<String> get stream => _controller.stream;

  /// Branche le canal natif (une seule fois pour la vie du process).
  void start() {
    if (_started) return;
    _started = true;
    _sub = _channel.receiveBroadcastStream().listen(
      (dynamic data) {
        if (data is String && data.startsWith(scheme)) {
          _controller.add(data);
        }
      },
      onError: (Object _) {
        // Canal natif absent (plateforme non Android) — silencieux.
      },
      cancelOnError: false,
    );
  }

  void dispose() {
    _sub?.cancel();
    _controller.close();
  }
}
