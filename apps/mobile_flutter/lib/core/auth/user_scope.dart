import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import 'academic_year_controller.dart';
import 'auth_controller.dart';

/// Périmètre serveur « Rôles × Pistes × Niveaux » du compte connecté —
/// transposition Flutter du `scope` renvoyé par `GET /context/bootstrap`
/// (AccessScopeService côté API). Utilisé par :
///   • le BADGE DE NIVEAU des en-têtes (shell école, portail enseignant) :
///     « Niveau maternel et primaire » / « Niveau secondaire » / « Tous les
///     niveaux » — exactement l'exigence UI du promoteur ;
///   • le verrouillage de la langue UI (mono-piste FR → français, EN →
///     anglais, sans sélecteur — même règle que I18nContext web) ;
///   • l'auto-restreinte des sélecteurs de niveaux (la liste /school-levels
///     est déjà filtrée côté API ; ce modèle permet l'affichage du périmètre).
class UserScope {
  const UserScope({
    this.levelCodes = const <String>[],
    this.levelIds = const <String>[],
    this.allLevels = false,
    this.trackCodes = const <String>[],
    this.allTracks = false,
    this.locale = 'fr',
    this.isTeacher = false,
    this.staffId,
    this.teacherId,
    this.classIds = const <String>[],
  });

  final List<String> levelCodes;
  final List<String> levelIds;
  final bool allLevels;
  final List<String> trackCodes;
  final bool allTracks;
  final String locale;
  final bool isTeacher;
  final String? staffId;
  final String? teacherId;
  final List<String> classIds;

  bool get resolved =>
      levelCodes.isNotEmpty || levelIds.isNotEmpty || allLevels;

  /// Mono-piste : la langue UI est verrouillée sur le profil (règle P4 web).
  bool get isMonoTrack => !allTracks && trackCodes.length == 1;

  /// Badge de niveau pour les en-têtes — libellés EXACTS de la consigne
  /// promoteur (« Niveau maternel et primaire », « Niveau secondaire »).
  /// null → le shell n'affiche pas le badge (compte transverse : le
  /// sélecteur de niveau des modules reste maître).
  String? get levelBadgeLabel {
    if (allLevels) return null; // promoteur/plateforme : rien à restreindre
    bool has(String code) => levelCodes.contains(code);
    final bool mat = has('MATERNELLE');
    final bool pri = has('PRIMAIRE');
    final bool sec = has('SECONDAIRE');
    if (mat && pri && !sec) return 'Niveau Maternel & Primaire';
    if (mat && !pri && !sec) return 'Niveau Maternelle';
    if (!mat && pri && !sec) return 'Niveau Primaire';
    if (!mat && !pri && sec) return 'Niveau Secondaire';
    if (pri && sec && !mat) return 'Niveau Primaire & Secondaire';
    if (mat && sec && !pri) return 'Niveau Maternel & Secondaire';
    if (mat && pri && sec) return null; // périmètre complet → pas de badge
    return null;
  }

  /// Badge de piste (« Piste francophone » / « Piste anglophone ») —
  /// affiché à côté du niveau quand le compte est mono-piste.
  String? get trackBadgeLabel {
    if (!isMonoTrack) return null;
    return trackCodes.first == 'EN' ? 'Piste anglophone' : 'Piste francophone';
  }

  factory UserScope.fromJson(Map<String, dynamic> json) {
    List<String> strList(dynamic v) => (v is List)
        ? v.whereType<String>().where((s) => s.isNotEmpty).toList()
        : const <String>[];
    return UserScope(
      levelCodes: strList(json['levelCodes']),
      levelIds: strList(json['levelIds']),
      allLevels: json['allLevels'] == true,
      trackCodes: strList(json['trackCodes']),
      allTracks: json['allTracks'] == true,
      locale: json['locale'] == 'en' ? 'en' : 'fr',
      isTeacher: json['isTeacher'] == true,
      staffId: json['staffId']?.toString(),
      teacherId: json['teacherId']?.toString(),
      classIds: strList(json['classIds']),
    );
  }
}

/// État global du scope — null tant que le bootstrap n'a pas répondu.
/// Un échec réseau est SILENCIEUX (badge simplement masqué) : jamais bloquant.
///
/// ⭐ 2026-12-12 — le bootstrap renvoie AUSSI l'année académique active
///    (context.service.ts) : elle était perdue — elle alimente désormais le
///    contexte global [AcademicYearController] (miroir TenantContext web).
///    Le scope définit aussi le header global `x-school-level-id` :
///    compte transverse → « ALL », périmètre mono-niveau → son id, sinon
///    aucun header (le périmètre serveur s'applique) — mêmes règles que
///    l'intercepteur axios web (client.ts l.95-125).
class UserScopeNotifier extends StateNotifier<UserScope?> {
  UserScopeNotifier(this._api, this._year) : super(null);

  final ApiClient _api;
  final AcademicYearController _year;

  /// GET /context/bootstrap — même appel que le TenantContext web.
  Future<void> refresh() async {
    try {
      final Response<dynamic> res = await _api.dio
          .get<dynamic>('/context/bootstrap');
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) {
        final dynamic scopeNode = d['scope'];
        state = scopeNode is Map<String, dynamic>
            ? UserScope.fromJson(scopeNode)
            : null;
        // ⭐ Année académique du bootstrap → contexte global (si vide).
        final dynamic yearNode = d['academicYear'];
        if (yearNode is Map<String, dynamic>) {
          _year.absorbBootstrap(
            yearNode['id']?.toString(),
            yearNode['name']?.toString(),
          );
        }
        // ⭐ Header global de niveau scolaire — règles du web (client.ts) :
        //    ALL pour les comptes transverses, l'id si périmètre mono-niveau,
        //    RIEN si multi-niveaux (le scope serveur filtre).
        final UserScope? s = state;
        if (s == null) {
          ApiClient.schoolLevelHeaderId = null;
        } else if (s.allLevels) {
          ApiClient.schoolLevelHeaderId = 'ALL';
        } else if (s.levelIds.length == 1) {
          ApiClient.schoolLevelHeaderId = s.levelIds.first;
        } else {
          ApiClient.schoolLevelHeaderId = null;
        }
      }
    } catch (_) {
      // Silencieux — le périmètre s'applique de toute façon côté serveur.
    }
  }

  void clear() {
    state = null;
    ApiClient.schoolLevelHeaderId = null;
  }
}

final StateNotifierProvider<UserScopeNotifier, UserScope?> userScopeProvider =
    StateNotifierProvider<UserScopeNotifier, UserScope?>(
        (Ref ref) => UserScopeNotifier(
              ref.watch(apiClientProvider),
              ref.watch(academicYearProvider.notifier),
            ));
