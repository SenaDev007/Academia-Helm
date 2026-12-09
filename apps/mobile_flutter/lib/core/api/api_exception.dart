import 'package:dio/dio.dart';

/// Exception levée quand une écriture a été mise en file OUTBOX hors ligne
/// (miroir QueuedOfflineWriteException web) : l'action EST enregistrée
/// localement et partira automatiquement dès le retour de la connexion.
/// Elle étend ApiException pour être interceptée par tous les écrans qui
/// affichent déjà `ApiException.message`.
class QueuedOfflineException extends ApiException {
  const QueuedOfflineException(String message, {this.eventId})
      : super(message: message, statusCode: null, isNetworkError: true);

  final String? eventId;

  @override
  String toString() => message;
}

/// Exception API normalisée avec message français prêt à afficher
/// (mêmes situations d'erreur que la web-app : identifiants, portail,
/// tenant requis, rate-limit, réseau…).
class ApiException implements Exception {
  final int? statusCode;
  final String message;
  final bool isNetworkError;

  const ApiException({
    this.statusCode,
    required this.message,
    this.isNetworkError = false,
  });

  factory ApiException.fromDio(DioException err) {
    // ⭐ Écriture mise en file hors ligne → message dédié (pas une erreur).
    final Object? inner = err.error;
    if (inner is QueuedOfflineException) return inner;

    final dynamic data = err.response?.data;
    String? serverMessage;
    if (data is Map<String, dynamic>) {
      serverMessage = (data['message'] ?? data['error'])?.toString();
    } else if (data is String && data.length < 300) {
      serverMessage = data;
    }

    switch (err.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return ApiException(
          statusCode: err.response?.statusCode,
          message:
              'Le serveur met trop de temps à répondre (démarrage à froid possible). Veuillez réessayer.',
          isNetworkError: true,
        );
      case DioExceptionType.connectionError:
      case DioExceptionType.unknown:
        return ApiException(
          statusCode: err.response?.statusCode,
          message:
              'Connexion au serveur impossible. Vérifiez votre accès Internet.',
          isNetworkError: true,
        );
      default:
        break;
    }

    final int? status = err.response?.statusCode;
    final String msg = serverMessage ?? '';
    switch (status) {
      case 400:
        return ApiException(statusCode: status, message: msg.isNotEmpty ? msg : 'Requête invalide.');
      case 401:
        return ApiException(statusCode: status, message: 'Email ou mot de passe incorrect.');
      case 403:
        if (msg.contains('PORTAL_MISMATCH')) {
          return ApiException(
            statusCode: status,
            message:
                "Ce compte doit se connecter via son portail d'origine. Sélectionnez le bon type de portail.",
          );
        }
        if (msg.contains('Tenant ID is required')) {
          return ApiException(
            statusCode: status,
            message: "Veuillez d'abord sélectionner votre établissement.",
          );
        }
        if (msg.contains('Tenant not found')) {
          return ApiException(
            statusCode: status,
            message: "Établissement introuvable ou inactif. Contactez le support.",
          );
        }
        if (msg.contains('does not belong')) {
          return ApiException(
            statusCode: status,
            message: "Ce compte n'appartient pas à cet établissement.",
          );
        }
        return ApiException(statusCode: status, message: msg.isNotEmpty ? msg : 'Accès refusé.');
      case 404:
        return ApiException(statusCode: status, message: 'Ressource introuvable.');
      case 429:
        return ApiException(
          statusCode: status,
          message: 'Trop de tentatives. Veuillez patienter un instant avant de réessayer.',
        );
      case 500:
      case 502:
      case 503:
        return ApiException(
          statusCode: status,
          message: 'Erreur du serveur. Veuillez réessayer dans quelques instants.',
        );
      default:
        return ApiException(statusCode: status, message: msg.isNotEmpty ? msg : 'Une erreur est survenue.');
    }
  }

  @override
  String toString() => message;
}
