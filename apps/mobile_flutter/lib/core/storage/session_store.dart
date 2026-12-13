import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// Stockage de session — tokens dans le coffre sécurisé Android
/// (Keystore + chiffrement AES-GCM natif), préférences non sensibles
/// dans SharedPreferences.
class SessionStore {
  /// ⭐ flutter_secure_storage 10 — le paramètre `encryptedSharedPreferences`
  ///    (Jetpack Security, déprécié par Google) est IGNORÉ : à la première
  ///    lecture, les données écrites par la v9 (EncryptedSharedPreferences)
  ///    sont AUTOMATIQUEMENT migrées vers les chiffreurs maison
  ///    (RSA-OAEP-SHA256 + AES-GCM). Les sessions existantes restent
  ///    donc lisibles — aucune déconnexion forcée après mise à jour.
  static const FlutterSecureStorage _secure = FlutterSecureStorage();

  static const String _kAccess = 'ah_access_token';
  static const String _kRefresh = 'ah_refresh_token';
  static const String _kServerSession = 'ah_server_session_id';
  static const String _kUser = 'ah_user';
  static const String _kTenant = 'ah_tenant';
  static const String _kPortalType = 'ah_portal_type';
  static const String _kSelectedSchool = 'ah_selected_school';
  static const String _kRememberEmail = 'ah_remember_email';
  static const String _kLastEmail = 'ah_last_email';
  static const String _kDeviceId = 'ah_device_id';
  // ⭐ Année scolaire sélectionnée — miroir du localStorage « academicYear »
  //    du web (persistance du choix, reprise à froid, mode hors ligne).
  static const String _kAcademicYear = 'ah_academic_year';

  SharedPreferences? _prefs;

  Future<SharedPreferences> get _sharedPrefs async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  // ── Tokens ──
  /// ⭐ déc. 2026 — portail parent : `refreshToken` peut être ABSENT (token
  ///   portal 24 h sans refresh — miroir web `portalSessionId`). Un appel
  ///   sans refresh SUPPRIME tout refresh résiduel d'une session précédente
  ///   (jamais de refresh croisé staff ↔ parent).
  Future<void> saveTokens({
    required String accessToken,
    String? refreshToken,
  }) async {
    await _secure.write(key: _kAccess, value: accessToken);
    if (refreshToken == null || refreshToken.isEmpty) {
      await _secure.delete(key: _kRefresh);
    } else {
      await _secure.write(key: _kRefresh, value: refreshToken);
    }
  }

  Future<String?> readAccessToken() => _secure.read(key: _kAccess);
  Future<String?> readRefreshToken() => _secure.read(key: _kRefresh);

  Future<void> saveServerSessionId(String? id) async {
    if (id == null || id.isEmpty) return;
    await _secure.write(key: _kServerSession, value: id);
  }

  Future<String?> readServerSessionId() => _secure.read(key: _kServerSession);

  // ── Utilisateur / tenant / portail ──
  Future<void> saveUser(UserModel user) =>
      _secure.write(key: _kUser, value: jsonEncode(user.toJson()));

  Future<UserModel?> readUser() async {
    final String? raw = await _secure.read(key: _kUser);
    if (raw == null) return null;
    try {
      return UserModel.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveTenant(TenantModel? tenant) async {
    if (tenant == null) return;
    await _secure.write(key: _kTenant, value: jsonEncode(tenant.toJson()));
  }

  Future<TenantModel?> readTenant() async {
    final String? raw = await _secure.read(key: _kTenant);
    if (raw == null) return null;
    try {
      return TenantModel.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> savePortalType(String portalType) =>
      _secure.write(key: _kPortalType, value: portalType);

  Future<String?> readPortalType() => _secure.read(key: _kPortalType);

  // ── Année scolaire sélectionnée (miroir localStorage web) ──
  Future<void> saveAcademicYear(String? id, String? name) async {
    if (id == null || id.isEmpty) return;
    await _secure.write(
      key: _kAcademicYear,
      value: jsonEncode(<String, dynamic>{'id': id, 'name': name}),
    );
  }

  Future<({String? id, String? name})> readAcademicYear() async {
    final String? raw = await _secure.read(key: _kAcademicYear);
    if (raw == null) return (id: null, name: null);
    try {
      final Map<String, dynamic> json = jsonDecode(raw) as Map<String, dynamic>;
      return (
        id: json['id']?.toString(),
        name: json['name']?.toString(),
      );
    } catch (_) {
      return (id: null, name: null);
    }
  }

  Future<void> clearAcademicYear() => _secure.delete(key: _kAcademicYear);

  // ── École choisie sur le portail (session de connexion) ──
  Future<void> saveSelectedSchool(PublicSchool school) =>
      _secure.write(key: _kSelectedSchool, value: jsonEncode(<String, dynamic>{
        'id': school.id,
        'name': school.name,
        'slug': school.effectiveSlug,
        'subdomain': school.subdomain,
        'logoUrl': school.logoUrl,
        'city': school.city,
        'schoolType': school.schoolType,
        'country': school.country,
      }));

  Future<PublicSchool?> readSelectedSchool() async {
    final String? raw = await _secure.read(key: _kSelectedSchool);
    if (raw == null) return null;
    try {
      return PublicSchool.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearSelectedSchool() => _secure.delete(key: _kSelectedSchool);

  // ── Mémorisation de l'identifiant par école (comme le web) ──
  Future<void> setRememberEmail(bool value) =>
      _sharedPrefs.then((SharedPreferences p) => p.setBool(_kRememberEmail, value));

  Future<bool> rememberEmailEnabled() =>
      _sharedPrefs.then((SharedPreferences p) => p.getBool(_kRememberEmail) ?? false);

  Future<void> saveLastEmail(String email) =>
      _sharedPrefs.then((SharedPreferences p) => p.setString(_kLastEmail, email.trim().toLowerCase()));

  Future<String?> readLastEmail() =>
      _sharedPrefs.then((SharedPreferences p) => p.getString(_kLastEmail));

  // ── Identifiant d'appareil (idempotence des push de sync — miroir du
  //    device_id localStorage du web) ──
  Future<String?> readDeviceId() async {
    final SharedPreferences p = await _sharedPrefs;
    String? id = p.getString(_kDeviceId);
    if (id == null || id.isEmpty) {
      id = 'dev-${DateTime.now().millisecondsSinceEpoch}-${_randHex(8)}';
      await p.setString(_kDeviceId, id);
    }
    return id;
  }

  // ── Purge complète (déconnexion) ──
  Future<void> clearSession() async {
    await _secure.delete(key: _kAccess);
    await _secure.delete(key: _kRefresh);
    await _secure.delete(key: _kServerSession);
    await _secure.delete(key: _kUser);
    await _secure.delete(key: _kTenant);
    await _secure.delete(key: _kPortalType);
    await _secure.delete(key: _kAcademicYear);
    await _secure.delete(key: kExamsScopeKey);
  }

  // ── Stockage clé/valeur générique sécurisé (module Examens : portée
  //    « niveau scolaire sélectionné » — miroir sessionStorage web
  //    « exams_selected_level »). Clé exportée pour la purge. ──
  Future<String?> instanceRead(String key) => _secure.read(key: key);
  Future<void> instanceWrite(String key, String value) => _secure.write(key: key, value: value);
  Future<void> instanceDelete(String key) => _secure.delete(key: key);
}

/// Clé de la portée niveau du module Examens — purgée à la déconnexion.
const String kExamsScopeKey = 'ah_exams_selected_level';

String _randHex(int length) {
  const String hex = '0123456789abcdef';
  final int now = DateTime.now().microsecondsSinceEpoch;
  final StringBuffer sb = StringBuffer();
  int seed = now;
  for (int i = 0; i < length; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    sb.write(hex[seed % 16]);
  }
  return sb.toString();
}

final Provider<SessionStore> sessionStoreProvider = Provider<SessionStore>((Ref ref) {
  return SessionStore();
});
