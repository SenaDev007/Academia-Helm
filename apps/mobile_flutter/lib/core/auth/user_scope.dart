import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../models/models.dart';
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
    this.schoolLevelCodes = const <String>[],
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

  /// ⭐ 2026-12-15 (retour promoteur) — NIVEAUX DE L'ÉCOLE (bootstrap
  ///    tenant.school.educationLevels) : périmètre COMPLET de
  ///    l'établissement, indépendant du périmètre de l'utilisateur
  ///    (levelCodes). Utilisé pour masquer les fonctionnalités d'un niveau
  ///    que l'école n'a pas activé (ex. onglet Cahier de Texte quand
  ///    l'école n'a PAS le secondaire — règle web
  ///    PedagogicalSpaceWorkspace + exige du promoteur : la direction ne
  ///    voit pas un onglet vide).
  final List<String> schoolLevelCodes;

  /// L'école possède-t-elle le secondaire ? (codes SECOND/COLLEGE/LYCEE)
  bool get schoolHasSecondary => schoolLevelCodes
      .any((String c) =>
          RegExp('SECOND|COLLEGE|LYCEE', caseSensitive: false).hasMatch(c));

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
      schoolLevelCodes: strList(json['schoolLevelCodes']),
    );
  }
}

/// Identité de l'école résolue PAR NIVEAU (exigence promoteur 2026-12-13) —
/// bloc `identity` du GET /context/bootstrap :
///   • maternelle/primaire et comptes transverses → identité GLOBALE de
///     l'établissement ;
///   • compte restreint au SEUL secondaire (directeur secondaire, enseignant
///     dont toutes les classes sont secondaires, parent avec enfants seulement
///     au secondaire) → identité PROPRE du secondaire telle que configurée
///     dans Paramètres > Identité (tenant_level_identity_profiles).
/// Source serveur unique : même résolution pour web et mobile.
class SchoolIdentity {
  final String? name;
  final String? logoUrl;
  final String? source;

  const SchoolIdentity({this.name, this.logoUrl, this.source});

  factory SchoolIdentity.fromJson(Map<String, dynamic> json) {
    String? str(dynamic v) =>
        (v == null || '$v'.trim().isEmpty) ? null : '$v'.trim();
    return SchoolIdentity(
      name: str(json['schoolName']),
      logoUrl: str(json['logoUrl']),
      source: str(json['source']),
    );
  }
}

/// État global de l'identité résolue — alimenté par le bootstrap,
/// purgé à la déconnexion.
class SchoolIdentityNotifier extends StateNotifier<SchoolIdentity?> {
  SchoolIdentityNotifier() : super(null);

  void absorb(Map<String, dynamic>? json) {
    state = json is Map<String, dynamic>
        ? SchoolIdentity.fromJson(json)
        : null;
  }

  void clear() => state = null;
}

final StateNotifierProvider<SchoolIdentityNotifier, SchoolIdentity?>
    schoolIdentityProvider =
    StateNotifierProvider<SchoolIdentityNotifier, SchoolIdentity?>((Ref ref) {
  return SchoolIdentityNotifier();
});

/// Vue consolidée pour les SHELLS (école, enseignant, parent) : identité
/// résolue par niveau (bootstrap), repli tenant sélectionné puis branding.
/// Le nom peut rester vide (flux enseignant avant sélection) — le shell
/// conserve sa propre chaîne de repli « Academia Helm ».
class EffectiveSchoolIdentity {
  final String name;
  final String? logoUrl;

  const EffectiveSchoolIdentity({required this.name, this.logoUrl});
}

final Provider<EffectiveSchoolIdentity> effectiveSchoolIdentityProvider =
    Provider<EffectiveSchoolIdentity>((Ref ref) {
  final SchoolIdentity? resolved = ref.watch(schoolIdentityProvider);
  final TenantBranding? branding = ref.watch(tenantBrandingProvider);
  final TenantModel? tenant = ref.watch(authControllerProvider).tenant;
  final String tenantFallback = (tenant?.name.isNotEmpty ?? false)
      ? tenant!.name
      : (branding?.name ?? '');
  final String name = (resolved?.name?.isNotEmpty ?? false)
      ? resolved!.name!
      : tenantFallback;
  final String? logoUrl = (resolved?.logoUrl?.isNotEmpty ?? false)
      ? resolved!.logoUrl
      : branding?.logoUrl;
  return EffectiveSchoolIdentity(name: name, logoUrl: logoUrl);
});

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
  UserScopeNotifier(this._api, this._year, this._identity) : super(null);

  final ApiClient _api;
  final AcademicYearController _year;
  final SchoolIdentityNotifier _identity;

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
        // ⭐ 2026-12-15 — niveaux COMPLETS de l'école (tenant.school
        //    .educationLevels du bootstrap) → scope.schoolLevelCodes : base
        //    du filtrage « l'école n'a pas ce niveau » (Cahier de Texte sans
        //    secondaire, etc.). Même source que le web (TenantContext).
        final List<String> schoolLevels = <String>[];
        final dynamic edu = d['tenant'] is Map<String, dynamic>
            ? (d['tenant'] as Map<String, dynamic>)['school']
            : null;
        final dynamic levelsNode = edu is Map<String, dynamic>
            ? edu['educationLevels']
            : null;
        if (levelsNode is List) {
          for (final dynamic lv in levelsNode) {
            if (lv is Map<String, dynamic>) {
              final String code =
                  (lv['code'] ?? lv['name'] ?? '')?.toString().toUpperCase() ?? '';
              if (code.isNotEmpty && !schoolLevels.contains(code)) {
                schoolLevels.add(code);
              }
            } else if (lv != null && '$lv'.trim().isNotEmpty) {
              final String code = '$lv'.trim().toUpperCase();
              if (!schoolLevels.contains(code)) schoolLevels.add(code);
            }
          }
        }
        final UserScope? currentScope = state;
        if (currentScope != null && schoolLevels.isNotEmpty) {
          state = UserScope(
            levelCodes: currentScope.levelCodes,
            levelIds: currentScope.levelIds,
            allLevels: currentScope.allLevels,
            trackCodes: currentScope.trackCodes,
            allTracks: currentScope.allTracks,
            locale: currentScope.locale,
            isTeacher: currentScope.isTeacher,
            staffId: currentScope.staffId,
            teacherId: currentScope.teacherId,
            classIds: currentScope.classIds,
            schoolLevelCodes: schoolLevels,
          );
        }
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
        // ⭐ 2026-12-13 — Identité de l'école résolue PAR NIVEAU (Paramètres
        //    > Identité) : les shells (école, enseignant, parent) affichent le
        //    nom/logo correspondant au périmètre de l'utilisateur connecté.
        final dynamic identityNode = d['identity'];
        _identity.absorb(
            identityNode is Map<String, dynamic> ? identityNode : null);
      }
    } catch (_) {
      // Silencieux — le périmètre s'applique de toute façon côté serveur.
    }
  }

  void clear() {
    state = null;
    ApiClient.schoolLevelHeaderId = null;
    _identity.clear();
  }
}

final StateNotifierProvider<UserScopeNotifier, UserScope?> userScopeProvider =
    StateNotifierProvider<UserScopeNotifier, UserScope?>(
        (Ref ref) => UserScopeNotifier(
              ref.watch(apiClientProvider),
              ref.watch(academicYearProvider.notifier),
              ref.watch(schoolIdentityProvider.notifier),
            ));
