import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

// ═══════════════════════════════════════════════════════════════════════════
// CONNEXION BIOMÉTRIQUE (⭐ 2026-12-19 — demande direction) :
//   « À la première connexion, l'application demande l'empreinte biométrique
//   ou la reconnaissance faciale afin que, sur ce même téléphone, les
//   prochaines connexions se fassent sans mot de passe ni identifiants. »
//
// Principe (même modèle que les apps bancaires) :
//   • les identifiants de la DERNIÈRE connexion réussie sont chiffrés dans
//     flutter_secure_storage (Keystore Android / Keychain iOS / DPAPI
//     Windows) — jamais en clair, jamais hors de l'appareil ;
//   • le déverrouillage exige une vérification biométrique RÉUSSIE du
//     BiometricPrompt système (empreinte digitale, visage ou iris) ;
//   • les identifiants débloqués rejouent le MÊME endpoint /auth/login que
//     une saisie manuelle — le serveur reste l'autorité (la biométrie ne
//     fait qu'éviter la ressaisie, elle ne crée AUCUNE session hors API).
//
// local_auth = plugin fédéré officiel :
//   Android → BiometricPrompt (androidx.biometric) ;
//   iOS     → Face ID / Touch ID (LocalAuthentication.framework) ;
//   Windows → Windows Hello (Microsoft API) — les 3 cibles de l'app.
// ═══════════════════════════════════════════════════════════════════════════

/// Type de biométrie disponible sur l'appareil — pilote le libellé et
/// l'icône affichés à l'utilisateur (« empreinte digitale », « reconnaissance
/// faciale »…).
enum BiometricKind { face, fingerprint, iris, unknown }

class BiometricAuthService {
  final LocalAuthentication _la = LocalAuthentication();

  /// L'appareil possède du matériel biométrique + la biométrie est
  /// activée au niveau système. Faux → toute la fonctionnalité reste
  /// invisible (aucun bouton, aucune proposition d'activation).
  Future<bool> canUse() async {
    try {
      final bool canCheck = await _la.canCheckBiometrics;
      if (!canCheck) return false;
      return await _la.isDeviceSupported();
    } catch (_) {
      // Plateforme non gérée, plugin indisponible… → fonctionnalité masquée.
      return false;
    }
  }

  /// Au moins UNE empreinte / un visage est ENREGISTRÉ dans l'OS.
  /// (canUse() peut être vrai sans enrollment → le prompt échouerait.)
  ///
  /// ⭐ 2026-12-20 — CORRECTION « biométrie indisponible » : depuis
  /// local_auth_android 1.0.x (API Pigeon), getAvailableBiometrics() ne
  /// renvoie PLUS les types physiques (face/fingerprint/iris) sur Android
  /// mais les CLASSIFICATIONS de sécurité du BiometricManager :
  ///   • BiometricType.weak   → biometrie de classe 2 enregistrée ;
  ///   • BiometricType.strong → biometrie de classe 3 enregistrée.
  /// Une empreinte digitale enregistrée (capteur classe 3) renvoyait donc
  /// [weak, strong] — un check `contains(fingerprint)` était TOUJOURS faux
  /// et l'app affichait « aucune empreinte ou visage enregistré » alors que
  /// le téléphone se déverrouillait avec l'empreinte. Les valeurs weak /
  /// strong sont désormais acceptées (le prompt système utilise de toute
  /// façon BIOMETRIC_WEAK | BIOMETRIC_STRONG — voir AuthenticationHelper).
  Future<bool> hasEnrolledBiometrics() async {
    try {
      final List<BiometricType> types = await _la.getAvailableBiometrics();
      return types.contains(BiometricType.face) ||
          types.contains(BiometricType.fingerprint) ||
          types.contains(BiometricType.iris) ||
          types.contains(BiometricType.weak) ||
          types.contains(BiometricType.strong);
    } catch (_) {
      return false;
    }
  }

  /// Type de biométrie principale enregistrée (visage prioritaire sur
  /// empreinte pour l'affichage — les deux déclenchent le même prompt).
  ///
  /// Android ne fournit que la classification (weak/strong) :
  ///   • strong (classe 3) = capteur d'empreinte conforme sur les
  ///     téléphones → libellé « empreinte digitale » ;
  ///   • weak uniquement (classe 2) = déverrouillage facial sur la
  ///     majorité des appareils → libellé « reconnaissance faciale ».
  /// iOS/macOS/Windows renvoient les types physiques exacts.
  Future<BiometricKind> kind() async {
    try {
      final List<BiometricType> types = await _la.getAvailableBiometrics();
      if (types.contains(BiometricType.face)) return BiometricKind.face;
      if (types.contains(BiometricType.fingerprint)) {
        return BiometricKind.fingerprint;
      }
      if (types.contains(BiometricType.iris)) return BiometricKind.iris;
      if (types.contains(BiometricType.strong)) {
        return BiometricKind.fingerprint;
      }
      if (types.contains(BiometricType.weak)) return BiometricKind.face;
    } catch (_) {
      // ignoré — libellé générique
    }
    return BiometricKind.unknown;
  }

  /// Affiche le BiometricPrompt système et retourne vrai si la vérification
  /// biométrique RÉUSSIT. Faux = annulation utilisateur, échec de
  /// reconnaissance, verrouillage (trop d'essais) ou matériel indisponible.
  ///
  /// • `biometricOnly: true` — strictement empreinte/visage/iris, JAMAIS de
  ///   repli sur le code PIN de l'écran verrouillé (consigne : la connexion
  ///   se fait « sans passer par le mot de passe » ; un simple code
  ///   d'écran de veille ne doit pas ouvrir une session école) ;
  /// • `stickyAuth: true` — la vérification reprend automatiquement si
  ///   l'app passe en arrière-plan pendant le prompt ;
  /// • `useErrorDialogs: true` — le système guide l'utilisateur (« déplacez
  ///   votre doigt », « repositionnez le visage ») sans code spécial.
  Future<bool> authenticate(String localizedReason) async =>
      (await authenticateWithMessage(localizedReason)).ok;

  /// ⭐ 2026-12-21 (retour promoteur « erreur de PIN ») — même prompt, mais
  /// chaque code d'erreur local_auth est TRADUIT en un message français clair.
  /// Avant : toute exception était avalée en `false` silencieux — sur un
  /// téléphone où l'enrôlement a disparu (empreinte effacée, verrouillage
  /// biométrique après trop d'essais de PIN…) l'app semblait « ne rien faire »
  /// ou affichait une erreur système anglaise inintelligible.
  ///
  /// Retour : (ok, error) — error = null pour une simple ANNULATION
  /// utilisateur (aucun message à afficher), message clair sinon.
  Future<({bool ok, String? error})> authenticateWithMessage(
      String localizedReason) async {
    try {
      final bool ok = await _la.authenticate(
        localizedReason: localizedReason,
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
          useErrorDialogs: true,
        ),
      );
      return (ok: ok, error: null);
    } on PlatformException catch (e) {
      final String? mapped = _kErrorMessages['${e.code}'];
      return (
        ok: false,
        error: mapped ??
            'Vérification biométrique indisponible (${e.code}) — '
                'connectez-vous avec vos identifiants.',
      );
    } catch (_) {
      return (
        ok: false,
        error: 'Vérification biométrique indisponible — '
            'connectez-vous avec vos identifiants.',
      );
    }
  }
}

/// Messages français par code d'erreur local_auth (Android BiometricPrompt /
/// iOS LocalAuthentication) — la famille « PIN » couvre les verrous liés au
/// code d'écran et au verrouillage biométrique après trop d'essais.
const Map<String, String> _kErrorMessages = <String, String>{
  // Enrôlement disparu ou jamais fait — le feature flag devient obsolète.
  'no_biometrics_enrolled':
      'Aucune empreinte ou visage enregistré sur ce téléphone — '
          'connectez-vous avec vos identifiants.',
  'no_biometric_enrolled':
      'Aucune empreinte ou visage enregistré sur ce téléphone — '
          'connectez-vous avec vos identifiants.',
  'not_enrolled':
      'Aucune empreinte ou visage enregistré sur ce téléphone — '
          'connectez-vous avec vos identifiants.',
  // Verrou d'écran / PIN du téléphone absent ou impliqué.
  'passcode_not_set':
      'Aucun verrou d\u2019écran (code PIN) n\u2019est configuré sur ce '
          'téléphone — configurez-le dans les réglages.',
  'pin_not_set':
      'Aucun code PIN n\u2019est configuré sur ce téléphone — configurez-le '
          'dans les réglages.',
  'no_device_credential':
      'Le code PIN de ce téléphone est requis mais indisponible — '
          'déverrouillez le téléphone puis réessayez.',
  // Verrouillage biométrique (trop d'échecs — souvent après des essais PIN).
  'locked_out':
      'Biométrie temporairement verrouillée (trop de tentatives) — '
          'déverrouillez le téléphone puis réessayez.',
  'permanently_locked_out':
      'Biométrie verrouillée après trop de tentatives — déverrouillez le '
          'téléphone avec son code PIN puis réessayez dans quelques minutes.',
  // Configuration Android manquante (MainActivity doit étendre FragmentActivity).
  'no_fragment_activity':
      'Configuration Android incomplète (FragmentActivity requise) — '
          'contactez le support Academia Helm.',
  'no_activity':
      'Configuration Android incomplète (activité indisponible) — '
          'contactez le support Academia Helm.',
};

/// Libellé utilisateur du type de biométrie (« l'empreinte digitale »,
/// « la reconnaissance faciale »…) — accord de l'article géré côté appelant.
String biometricLabel(BiometricKind kind) {
  switch (kind) {
    case BiometricKind.face:
      return 'reconnaissance faciale';
    case BiometricKind.fingerprint:
      return 'empreinte digitale';
    case BiometricKind.iris:
      return "reconnaissance d'iris";
    case BiometricKind.unknown:
      return 'biométrie';
  }
}

final Provider<BiometricAuthService> biometricServiceProvider =
    Provider<BiometricAuthService>((Ref ref) => BiometricAuthService());
