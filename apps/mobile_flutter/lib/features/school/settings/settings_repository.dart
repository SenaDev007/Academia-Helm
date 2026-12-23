import 'dart:convert';

import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du module PARAMÈTRES (module transversal) — appelle les MÊMES
// endpoints NestJS que la page web /app/settings (settings.controller.ts,
// whatsapp-settings.controller.ts, school-email, auth/devices, onboarding).
//
// Carte d'endpoints (parité web exacte) :
//   • Identité    → GET/POST /settings/identity, /settings/identity/history,
//                   POST /settings/identity/activate/:versionId,
//                   GET/PUT /settings/identity/geolocation
//   • Groupe      → GET /onboarding/annex/eligibility, POST /onboarding/annex,
//                   GET /onboarding/subdomain/check/:sub
//   • Années      → GET/POST /settings/academic-years, GET /active,
//                   POST /:id/activate | /close | /duplicate,
//                   POST /generate-next, PUT /:id, DELETE /:id
//   • Bilingue    → GET/PUT /settings/bilingual, GET check-migration,
//                   GET billing-impact
//   • Structure   → GET/PUT /settings/pedagogical-structure,
//                   PUT /settings/education/levels/:id/enabled,
//                   GET/POST /settings/education/series
//   • Signature   → GET/PUT/DELETE /settings/director-signature
//   • Modules     → GET /settings/features, POST /settings/features/:code/
//                   enable | disable
//   • Rôles       → GET/POST /settings/roles, GET /settings/permissions,
//                   GET /settings/users, POST /settings/users/:id/
//                   assign-role | revoke-role
//   • E-mail      → GET /school-email, POST /school-email/test,
//                   GET /school-email/log, POST /school-email/disconnect
//   • WhatsApp    → GET /settings/whatsapp, PUT /settings/whatsapp/preferences
//   • Facturation → GET /settings/billing, /billing/summary, /billing/plans,
//                   /billing/invoices, POST /billing/change-plan, PUT /billing
//   • Sécurité    → GET/PUT /settings/security
//   • Appareils   → GET /auth/devices/connected, /login-history,
//                   POST /auth/devices/:deviceId/approve,
//                   DELETE /auth/devices/:deviceId
// Échec silencieux par appel (section vide), comme le web.
// ═══════════════════════════════════════════════════════════════════════════

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['versions'] as List<dynamic>? ??
              data['plans'] as List<dynamic>? ??
              data['invoices'] as List<dynamic>? ??
              data['modules'] as List<dynamic>? ??
              data['roles'] as List<dynamic>? ??
              data['users'] as List<dynamic>? ??
              data['entries'] as List<dynamic>? ??
              data['devices'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

Map<String, dynamic>? _asMap(dynamic data) =>
    data is Map<String, dynamic> ? data : null;

class SettingsRepository {
  SettingsRepository(this._dio);

  final Dio _dio;

  // ── Identité (versionnée) ─────────────────────────────────────────────────

  /// GET /settings/identity — profil d'identité actif.
  Future<Map<String, dynamic>?> identity() async =>
      _asMap(await _getRaw('/settings/identity'));

  /// POST /settings/identity — crée une NOUVELLE version (source légale de
  /// vérité). `body` inclut `changeReason` (requis côté web).
  Future<Map<String, dynamic>?> createIdentityVersion(
          Map<String, dynamic> body) =>
      _postMap('/settings/identity', body);

  /// GET /settings/identity/history — historique des versions.
  Future<List<Map<String, dynamic>>> identityHistory({int limit = 20}) async {
    final dynamic data = await _getRaw('/settings/identity/history',
        query: <String, dynamic>{'limit': '$limit'});
    return _asMapList(data);
  }

  /// PUT /settings/identity/activate/:versionId — restaure une version.
  /// ⭐ FIX 2026-12-11 : le backend n'expose QUE @Put('identity/activate/:versionId')
  ///    (settings.controller.ts:749) — avant : POST → 404 systématique, la
  ///    restauration de version était cassée côté mobile avec échec silencieux
  ///    (l'erreur étant avalée par le catch, l'utilisateur ne voyait qu'un
  ///    générique « Erreur lors de l'enregistrement »).
  Future<Map<String, dynamic>?> activateIdentityVersion(
          String versionId, String reason) =>
      _putMap('/settings/identity/activate/$versionId',
          <String, dynamic>{'changeReason': reason});

  /// GET /settings/identity/geolocation — pointage géolocalisé.
  Future<Map<String, dynamic>?> geolocation() async =>
      _asMap(await _getRaw('/settings/identity/geolocation'));

  /// PUT /settings/identity/geolocation.
  Future<bool> saveGeolocation(Map<String, dynamic> body) =>
      _action(() => _dio.put<dynamic>('/settings/identity/geolocation', data: body));

  // ── Identité du niveau SECONDAIRE (override documents du secondaire) ──────
  // ⭐ 2026-12-18 — parité web complète de l'onglet Identité : écoles
  //    maternelle+primaire+secondaire dont le secondaire porte un nom, des
  //    contacts et un logo DIFFÉRENTS (bulletins, reçus, listes, PV…).
  //    GET → { configured: bool, profile?: {...} } · PUT → upsert · DELETE.

  /// GET /settings/identity/secondary.
  Future<Map<String, dynamic>?> secondaryIdentity() async =>
      _asMap(await _getRaw('/settings/identity/secondary'));

  /// PUT /settings/identity/secondary — enregistre l'identité du secondaire.
  Future<bool> saveSecondaryIdentity(Map<String, dynamic> body) =>
      _action(() => _dio.put<dynamic>('/settings/identity/secondary', data: body));

  /// DELETE /settings/identity/secondary — retour à l'identité unique.
  Future<bool> deleteSecondaryIdentity(String reason) =>
      _action(() => _dio.delete<dynamic>('/settings/identity/secondary',
          data: <String, dynamic>{'reason': reason}));

  // ── Écoles & Groupe (promoteur) ───────────────────────────────────────────

  /// GET /onboarding/annex/eligibility — éligibilité école annexe.
  Future<Map<String, dynamic>?> annexEligibility() async =>
      _asMap(await _getRaw('/onboarding/annex/eligibility'));

  /// GET /onboarding/subdomain/check/:sub — disponibilité d'un sous-domaine.
  Future<Map<String, dynamic>?> checkSubdomain(String sub) async =>
      _asMap(await _getRaw('/onboarding/subdomain/check/$sub'));

  /// POST /onboarding/annex — crée le draft d'une école annexe.
  Future<Map<String, dynamic>?> createAnnex(Map<String, dynamic> body) =>
      _postMap('/onboarding/annex', body);

  // ── Années scolaires ──────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> academicYears() async =>
      _asMapList(await _getRaw('/settings/academic-years'));

  Future<Map<String, dynamic>?> activeAcademicYear() async =>
      _asMap(await _getRaw('/settings/academic-years/active'));

  Future<Map<String, dynamic>?> createAcademicYear(Map<String, dynamic> body) =>
      _postMap('/settings/academic-years', body);

  Future<bool> updateAcademicYear(String id, Map<String, dynamic> body) =>
      _action(() => _dio.put<dynamic>('/settings/academic-years/$id', data: body));

  Future<bool> deleteAcademicYear(String id) =>
      _action(() => _dio.delete<dynamic>('/settings/academic-years/$id'));

  Future<bool> activateAcademicYear(String id) =>
      _action(() => _dio.post<dynamic>('/settings/academic-years/$id/activate'));

  Future<bool> closeAcademicYear(String id) =>
      _action(() => _dio.post<dynamic>('/settings/academic-years/$id/close'));

  Future<bool> duplicateAcademicYear(String id) =>
      _action(() => _dio.post<dynamic>('/settings/academic-years/$id/duplicate'));

  Future<bool> generateNextYear() =>
      _action(() => _dio.post<dynamic>('/settings/academic-years/generate-next'));

  // ── Périodes académiques (miroir settings.service.ts web) ─────────────────

  /// GET /settings/academic-years/:id/periods — périodes de l'année
  /// (trimestres / semestres / séquences).
  Future<List<Map<String, dynamic>>> academicPeriods(String yearId) async =>
      _asMapList(await _getRaw('/settings/academic-years/$yearId/periods'));

  /// POST /settings/academic-years/:id/periods/create-default — les 3
  /// trimestres par défaut (route BFF web : « bootstrap »).
  Future<bool> createDefaultAcademicPeriods(String yearId) =>
      _action(() =>
          _dio.post<dynamic>('/settings/academic-years/$yearId/periods/create-default'));

  /// POST /settings/academic-years/:id/periods — création manuelle
  /// { name, type, periodOrder, startDate, endDate }.
  Future<bool> createAcademicPeriod(String yearId, Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>(
          '/settings/academic-years/$yearId/periods', data: body));

  /// PUT /settings/periods/:id — modification { name?, type?, periodOrder?,
  /// startDate?, endDate? } (bloquée côté serveur si période clôturée).
  Future<bool> updateAcademicPeriod(String id, Map<String, dynamic> body) =>
      _action(() => _dio.put<dynamic>('/settings/periods/$id', data: body));

  /// POST /settings/periods/:id/activate — une seule période active à la fois.
  Future<bool> activateAcademicPeriod(String id) =>
      _action(() => _dio.post<dynamic>('/settings/periods/$id/activate'));

  /// POST /settings/periods/:id/close — bloque les modifications
  /// notes/absences de la période.
  Future<bool> closeAcademicPeriod(String id) =>
      _action(() => _dio.post<dynamic>('/settings/periods/$id/close'));

  // ── Calendrier scolaire (section fusionnée dans « Année scolaire ») ───────

  /// GET /settings/school-calendar-config → { config, isCustom } — règles de
  /// calcul automatique des dates (pré-rentrée, rentrée, fin d'année,
  /// fins de trimestre). Calendrier type Bénin par défaut.
  Future<Map<String, dynamic>?> schoolCalendarConfig() async =>
      _asMap(await _getRaw('/settings/school-calendar-config'));

  /// PUT /settings/school-calendar-config — Partial<SchoolCalendarConfig>.
  Future<bool> updateSchoolCalendarConfig(Map<String, dynamic> body) =>
      _action(() => _dio.put<dynamic>('/settings/school-calendar-config', data: body));

  /// POST /settings/school-calendar-config/reset — retour au calendrier Bénin.
  Future<bool> resetSchoolCalendarConfig() =>
      _action(() => _dio.post<dynamic>('/settings/school-calendar-config/reset'));

  // ── Bilingue ──────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> bilingual() async =>
      _asMap(await _getRaw('/settings/bilingual'));

  Future<bool> saveBilingual(Map<String, dynamic> body) =>
      _action(() => _dio.put<dynamic>('/settings/bilingual', data: body));

  Future<Map<String, dynamic>?> bilingualCheckMigration() async =>
      _asMap(await _getRaw('/settings/bilingual/check-migration'));

  Future<Map<String, dynamic>?> bilingualBillingImpact() async =>
      _asMap(await _getRaw('/settings/bilingual/billing-impact'));

  // ⭐ 2026-12-18 — parité web complète de l'onglet Bilingue : flux OTP
  //    d'activation sécurisée, statut d'expiration et création de la
  //    structure EN (seed manuel).

  /// POST /settings/bilingual/request-otp — demande un code OTP (email).
  Future<bool> requestBilingualOtp() =>
      _action(() => _dio.post<dynamic>('/settings/bilingual/request-otp',
          data: <String, dynamic>{}));

  /// GET /settings/bilingual/expiry-status — expiration + OTP en cours.
  Future<Map<String, dynamic>?> bilingualExpiryStatus() async =>
      _asMap(await _getRaw('/settings/bilingual/expiry-status'));

  /// POST /settings/bilingual/seed-en-structure — crée la structure EN.
  Future<bool> seedEnStructure() =>
      _action(() => _dio.post<dynamic>('/settings/bilingual/seed-en-structure',
          data: <String, dynamic>{}));

  // ── Structure pédagogique ─────────────────────────────────────────────────

  Future<Map<String, dynamic>?> pedagogicalStructure() async =>
      _asMap(await _getRaw('/settings/pedagogical-structure'));

  Future<bool> savePedagogicalStructure(Map<String, dynamic> body) =>
      _action(() => _dio.put<dynamic>('/settings/pedagogical-structure', data: body));

  /// PUT /settings/education/levels/:id/enabled — activer/désactiver un niveau.
  Future<bool> setLevelEnabled(String id, bool enabled) => _action(() =>
      _dio.put<dynamic>('/settings/education/levels/$id/enabled',
          data: <String, dynamic>{'enabled': enabled}));

  Future<List<Map<String, dynamic>>> educationSeries() async =>
      _asMapList(await _getRaw('/settings/education/series'));

  // ⭐ 2026-12-18 — parité web de l'onglet Structure : initialisation, CRUD
  //    séries, classes officielles (classrooms) et sections physiques.

  /// POST /settings/education/structure/initialize — structure par défaut.
  Future<bool> initializeEducationStructure() =>
      _action(() => _dio.post<dynamic>(
          '/settings/education/structure/initialize',
          data: <String, dynamic>{}));

  /// POST /settings/education/series — { name, levelId?, cycle? }.
  Future<bool> createEducationSeries(Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>('/settings/education/series', data: body));

  /// DELETE /settings/education/series/:id.
  Future<bool> deleteEducationSeries(String id) =>
      _action(() => _dio.delete<dynamic>('/settings/education/series/$id'));

  /// GET /settings/education/classrooms?academic_year_id=… — classes
  /// officielles par année (miroir web getEducationClassrooms).
  Future<List<Map<String, dynamic>>> educationClassrooms(String academicYearId) async =>
      _asMapList(await _getRaw('/settings/education/classrooms',
          query: <String, dynamic>{'academic_year_id': academicYearId}));

  /// POST /settings/education/classrooms — classe officielle par année.
  Future<bool> createEducationClassroom(Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>('/settings/education/classrooms', data: body));

  /// DELETE /settings/education/classrooms/:id (refusée si élèves liés).
  Future<bool> deleteEducationClassroom(String id) =>
      _action(() => _dio.delete<dynamic>('/settings/education/classrooms/$id'));

  /// GET /pedagogy/academic-structure/sections?academicYearId=… — sections
  /// physiques A/B/C (miroir web settings page.tsx).
  Future<List<Map<String, dynamic>>> classSections(String academicYearId) async =>
      _asMapList(await _getRaw('/pedagogy/academic-structure/sections',
          query: <String, dynamic>{'academicYearId': academicYearId}));

  /// POST /pedagogy/academic-structure/sections — création multiple
  /// { officialClassId, count, academicYearId } (CE1 A/B/C…).
  Future<bool> createClassSections(Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>(
          '/pedagogy/academic-structure/sections', data: body));

  /// DELETE /pedagogy/academic-structure/sections/:id.
  Future<bool> deleteClassSection(String id) =>
      _action(() => _dio.delete<dynamic>('/pedagogy/academic-structure/sections/$id'));

  /// POST /pedagogy/academic-structure/sections/sync?academicYearId=… —
  /// synchronisation des sections (création des manquantes).
  Future<bool> syncClassSections(String academicYearId) => _action(() =>
      _dio.post<dynamic>('/pedagogy/academic-structure/sections/sync',
          queryParameters: <String, dynamic>{'academicYearId': academicYearId},
          data: <String, dynamic>{}));

  // ── Signature de direction ────────────────────────────────────────────────
  // ⭐ 2026-12-09 — CORRECTIF « zone de signature absente » : le mobile
  //    consomme désormais le MÊME endpoint que le web (/hr/director-signature,
  //    payload { levels[], hasFiches, signatureDataUrl, staffName }). L'ancien
  //    /settings/director-signature reconnaissait une liste de rôles de
  //    direction PLUS NARROW (sans DIRECTEUR_DES_ETUDES ni SUPER_DIRECTOR) et
  //    la zone disparaissait pour un directeur maternel+secondaire ou un
  //    promoteur désigné directeur, alors qu'elle s'affichait côté web.

  /// GET /hr/director-signature — niveaux dirigés + signature enregistrée.
  /// ⭐ STRICT (gap G4) : les erreurs réseau sont RELANCÉES — l'écran
  ///    Paramètres distingue « erreur réseau » (onglet AFFICHÉ, bannière +
  ///    Réessayer) de « pas de poste de direction » (onglet masqué). Le
  ///    _getRaw générique avalait les DioException → null → onglet masqué
  ///    à tort pour un directeur légitime hors connexion.
  Future<Map<String, dynamic>?> directorSignature() async {
    try {
      return _asMap(await _dio.get<dynamic>('/hr/director-signature'));
    } on DioException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  /// POST /hr/director-signature — enregistrer la signature (le backend
  /// n'expose QUE POST : le PUT historique renvoyait une erreur 404/405).
  Future<bool> saveDirectorSignature(Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>('/hr/director-signature', data: body));

  Future<bool> deleteDirectorSignature() =>
      _action(() => _dio.delete<dynamic>('/hr/director-signature'));

  // ── Ma signature « métier » (self-service /hr/my-signature) ───────────────
  // ⭐ Parité web 2026-12-08 : chaque métier de l'administration (secrétaire,
  // secrétaire-comptable, comptable, surveillant, censeur…) enregistre SA
  // signature UNE FOIS dans SON module Paramètres (/app/<portail>/settings
  // côté web) — staff.signatureDataUrl, apposée automatiquement sur les
  // documents officiels du métier (reçus Finance, reçus Shop, PV…).

  /// GET /hr/my-signature — état de la signature du staff connecté.
  Future<Map<String, dynamic>?> mySignature() async =>
      _asMap(await _getRaw('/hr/my-signature'));

  /// POST /hr/my-signature — enregistrer / remplacer la signature.
  Future<bool> saveMySignature(Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>('/hr/my-signature', data: body));

  /// DELETE /hr/my-signature — supprimer la signature.
  Future<bool> deleteMySignature() =>
      _action(() => _dio.delete<dynamic>('/hr/my-signature'));

  // ── Signature ENSEIGNANT (miroir web /app/teacher/parametres, LOT 217) ────
  // ⭐ FIX 2026-12-14 : le module Paramètres enseignant utilisait
  // /hr/my-signature (table staff) → erreur systématique « Aucun dossier
  // personnel (staff) n'est relié à votre compte » pour les enseignants
  // (leurs comptes User n'ont PAS de fiche staff.userId). Le web enseignant
  // utilise /pedagogy-space/teacher-signature (table teachers.signatureUrl)
  // — c'est l'endpoint qu'il faut, avec la même résolution serveur
  // resolveTeacherId (anti-usurpation, profil du caller prime).
  //   GET    /pedagogy-space/teacher-signature?userId=…
  //          → { signatureUrl, hasTeacherProfile, teacherId? }
  //   POST   /pedagogy-space/teacher-signature { userId, signatureUrl }
  //   DELETE /pedagogy-space/teacher-signature?userId=…

  /// GET — état de la signature de l'enseignant connecté.
  Future<Map<String, dynamic>?> teacherSignature(String userId) async =>
      _asMap(await _getRaw(
          '/pedagogy-space/teacher-signature?userId=${Uri.encodeComponent(userId)}'));

  /// POST — enregistrer / remplacer la signature (data-URL base64 PNG).
  Future<void> saveTeacherSignature(String userId, String signatureUrl) async {
    try {
      await _dio.post<dynamic>('/pedagogy-space/teacher-signature',
          data: <String, dynamic>{'userId': userId, 'signatureUrl': signatureUrl});
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// DELETE — supprimer la signature.
  Future<void> deleteTeacherSignature(String userId) async {
    try {
      await _dio.delete<dynamic>(
          '/pedagogy-space/teacher-signature?userId=${Uri.encodeComponent(userId)}');
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  // ── Modules (feature flags) ───────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> features() async =>
      _asMapList(await _getRaw('/settings/features'));

  Future<bool> enableFeature(String code) => _action(
      () => _dio.post<dynamic>('/settings/features/$code/enable',
          data: <String, dynamic>{}));

  Future<bool> disableFeature(String code) => _action(
      () => _dio.post<dynamic>('/settings/features/$code/disable',
          data: <String, dynamic>{}));

  // ⭐ 2026-12-18 — parité web onglet Modules : toggles GLOBAUX
  //    « Tous les modules affichés » (enable-all / disable-all).
  Future<bool> enableAllFeatures() => _action(() =>
      _dio.post<dynamic>('/settings/features/enable-all',
          data: <String, dynamic>{}));

  Future<bool> disableAllFeatures() => _action(() =>
      _dio.post<dynamic>('/settings/features/disable-all',
          data: <String, dynamic>{}));

  // ── Rôles & utilisateurs (RBAC) ───────────────────────────────────────────

  Future<List<Map<String, dynamic>>> roles() async =>
      _asMapList(await _getRaw('/settings/roles'));

  Future<Map<String, dynamic>?> createRole(Map<String, dynamic> body) =>
      _postMap('/settings/roles', body);

  Future<List<Map<String, dynamic>>> permissions() async =>
      _asMapList(await _getRaw('/settings/permissions'));

  Future<List<Map<String, dynamic>>> usersWithRoles() async =>
      _asMapList(await _getRaw('/settings/users'));

  Future<bool> assignRole(String userId, String roleId) => _action(() =>
      _dio.post<dynamic>('/settings/users/$userId/assign-role',
          data: <String, dynamic>{'roleId': roleId}));

  Future<bool> revokeRole(String userId, String roleId) => _action(() =>
      _dio.post<dynamic>('/settings/users/$userId/revoke-role',
          data: <String, dynamic>{'roleId': roleId}));

  // ⭐ 2026-12-18 — parité web onglet Rôles : matrice des permissions
  //    (édition PUT) + initialisation RBAC.

  /// PUT /settings/roles/:id/permissions — { permissionIds } (matrice).
  Future<bool> updateRolePermissions(String roleId, List<String> permissionIds) =>
      _action(() => _dio.put<dynamic>('/settings/roles/$roleId/permissions',
          data: <String, dynamic>{'permissionIds': permissionIds}));

  /// POST /settings/rbac/ensure-initialized — crée rôles + permissions
  /// plateforme/école si absents (bouton « Initialiser » web).
  Future<bool> ensureRbacInitialized() =>
      _action(() => _dio.post<dynamic>('/settings/rbac/ensure-initialized',
          data: <String, dynamic>{}));

  // ── E-mail école ──────────────────────────────────────────────────────────

  // ⭐ Sondes production : le contrôleur NestJS expose GET /school-email/status
  // (le BFF web /api/school-email le résume) — pas GET /school-email.
  Future<Map<String, dynamic>?> schoolEmail() async =>
      _asMap(await _getRaw('/school-email/status'));

  Future<bool> sendTestEmail(String recipient, {String? levelCategory}) =>
      _action(() => _dio.post<dynamic>('/school-email/test', data: <String, dynamic>{
            'recipient': recipient,
            if (levelCategory != null) 'levelCategory': levelCategory,
          }));

  Future<List<Map<String, dynamic>>> schoolEmailLog() async {
    final dynamic data = await _getRaw('/school-email/log');
    return _asMapList(data);
  }

  Future<bool> disconnectSchoolEmail({String? levelCategory}) => _action(
      () => _dio.post<dynamic>('/school-email/disconnect',
          data: <String, dynamic>{
            if (levelCategory != null) 'levelCategory': levelCategory,
          }));

  // ── WhatsApp ──────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> whatsappOverview() async =>
      _asMap(await _getRaw('/settings/whatsapp'));

  // ⭐ Sondes production : préférences via POST /settings/whatsapp/preferences
  // (PUT /preferences n'existe pas côté API — 404).
  Future<bool> saveWhatsappPreferences(Map<String, dynamic> body) => _action(
      () => _dio.post<dynamic>('/settings/whatsapp/preferences', data: body));

  // ⭐ Messages bloqués WhatsApp (CDC §4.7 — renvoi MANUEL, jamais auto) :
  // web getWhatsappBlocked → GET /api/settings/whatsapp/blocked ;
  // web resendWhatsappBlocked → POST /api/settings/whatsapp/blocked/:id/resend
  // (settings.service.ts :893 / :903).
  Future<List<Map<String, dynamic>>> whatsappBlocked() async =>
      _asMapList(await _getRaw('/settings/whatsapp/blocked'));

  Future<bool> resendWhatsappBlocked(String id) => _action(
      () => _dio.post<dynamic>('/settings/whatsapp/blocked/$id/resend',
          data: <String, dynamic>{}));

  // ⭐ 2026-12-21 — parité web §6-bis « Numéros non WhatsApp » (avis Meta AI,
  //    registre 131026) : liste + déblocage MANUEL, jamais de retry auto.
  //    web getWhatsappInvalidNumbers → GET /api/settings/whatsapp/invalid-numbers
  //    web unlockWhatsappInvalidNumber → POST /api/settings/whatsapp/invalid-numbers/:id/unlock
  //    (settings.service.ts :928 / :938 — mêmes endpoints, mêmes labels).

  /// GET /settings/whatsapp/invalid-numbers — { total, last30d, items[] }.
  Future<Map<String, dynamic>?> whatsappInvalidNumbers() async =>
      _asMap(await _getRaw('/settings/whatsapp/invalid-numbers'));

  /// POST /settings/whatsapp/invalid-numbers/:id/unlock — retirer le numéro du
  /// registre : le prochain envoi repasse par la vérification WhatsApp.
  Future<bool> unlockWhatsappInvalidNumber(String id) => _action(
      () => _dio.post<dynamic>('/settings/whatsapp/invalid-numbers/$id/unlock',
          data: <String, dynamic>{}));

  // ⭐ 2026-12-21 — BOÎTE DE RÉCEPTION WHATSAPP (réponses des parents, miroir
  //    web « Réponses WhatsApp » de Helm Connect) : les parents répondent aux
  //    messages de l'école ; ces réponses sont ingérées par le webhook Meta
  //    dans whatsapp_conversations / whatsapp_inbox_messages. Endpoints :
  //    GET /whatsapp/inbox/conversations (+ messages) · POST read · POST reply.
  //    Contrairement aux helpers silencieux ci-dessus, la RÉPONSE expose
  //    l'erreur renvoyée par l'API (fenêtre 24 h expirée, échec Meta…) pour
  //    l'afficher clairement au secrétariat.

  /// GET /whatsapp/inbox/conversations — liste paginée des conversations.
  /// Retour { data[], total, totalPages, unreadTotal } ou null (échec).
  /// ⭐ 2026-12-23 — [tenantId] REQUIS : les endpoints /whatsapp/inbox/* sont
  ///   @Public côté API et lisent le tenant depuis req.user (ABSENT sur les
  ///   appels @Public) OU depuis query ?tenantId= — le web l'injecte depuis
  ///   son cookie (BFF) ; le mobile appelle l'API DIRECTE et devait donc
  ///   passer le tenant explicitement (avant : BadRequest « tenantId is
  ///   required » → « Impossible de charger les conversations — vérifiez la
  ///   connexion » alors que la connexion était bonne).
  Future<Map<String, dynamic>?> whatsappInboxConversations({
    required String tenantId,
    String? search,
    String? status,
    int page = 1,
    int pageSize = 25,
  }) async =>
      _asMap(await _getRaw('/whatsapp/inbox/conversations', query: <String, dynamic>{
        'tenantId': tenantId,
        if (search != null && search.isNotEmpty) 'search': search,
        if (status != null && status.isNotEmpty) 'status': status,
        'page': '$page',
        'pageSize': '$pageSize',
      }));

  /// GET /whatsapp/inbox/conversations/:id/messages — fil chronologique +
  /// conversation + fenêtre de réponse 24 h ({ open, expiresAt, remainingMs }).
  Future<Map<String, dynamic>?> whatsappInboxMessages(
      String conversationId,
      {required String tenantId,
      int page = 1,
      int pageSize = 100}) async =>
      _asMap(await _getRaw('/whatsapp/inbox/conversations/$conversationId/messages',
          query: <String, dynamic>{
            'tenantId': tenantId,
            'page': '$page',
            'pageSize': '$pageSize',
          }));

  /// GET /whatsapp/inbox/stats — compteur d'en-tête.
  Future<Map<String, dynamic>?> whatsappInboxStats(
          {required String tenantId}) async =>
      _asMap(await _getRaw('/whatsapp/inbox/stats',
          query: <String, dynamic>{'tenantId': tenantId}));

  /// POST /whatsapp/inbox/conversations/:id/read — marquer la conversation lue.
  Future<bool> whatsappInboxMarkRead(String conversationId,
          {required String tenantId}) =>
      _action(() =>
          _dio.post<dynamic>(
              '/whatsapp/inbox/conversations/$conversationId/read',
              queryParameters: <String, dynamic>{'tenantId': tenantId},
              data: <String, dynamic>{}));

  /// POST /whatsapp/inbox/conversations/:id/reply — réponse écrite de l'école
  /// (fenêtre 24 h Meta). Retourne { ok, message? } : ok=true → wamid renvoyé ;
  /// sinon `message` contient l'erreur française à afficher (EXPIRED_WINDOW,
  /// erreur Meta, conversation introuvable…).
  Future<Map<String, String>> whatsappInboxReply(
      String conversationId, String text, String? senderName,
      {required String tenantId}) async {
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>('/whatsapp/inbox/conversations/$conversationId/reply',
              queryParameters: <String, dynamic>{'tenantId': tenantId},
              data: <String, dynamic>{
                'text': text,
                if (senderName != null && senderName.isNotEmpty)
                  'senderName': senderName,
              })
          .timeout(const Duration(seconds: 40));
      if (res.statusCode != null && res.statusCode! >= 200 && res.statusCode! < 300) {
        return const <String, String>{'ok': 'true'};
      }
      return <String, String>{
        'ok': 'false',
        'message': 'Échec de l\u2019envoi (HTTP ${res.statusCode})',
      };
    } on DioException catch (e) {
      // L'API renvoie { message: '…' } pour EXPIRED_WINDOW / META_ERROR —
      // le message français du backend est affiché tel quel (miroir web).
      final dynamic body = e.response?.data;
      String? msg;
      if (body is Map) {
        final dynamic m = body['message'] ?? body['error'];
        if (m != null && '$m'.isNotEmpty) msg = '$m';
      }
      if (msg != null && msg.startsWith('{') && msg.contains('"message"')) {
        // Le backend renvoie parfois l'erreur métier JSON-stringifiée
        // ({ code: EXPIRED_WINDOW, message: « … » }) dans `message` → extraire.
        try {
          final Map<String, dynamic> parsed =
              jsonDecode(msg) as Map<String, dynamic>;
          if (parsed['message'] != null) msg = '${parsed['message']}';
        } catch (_) {}
      }
      return <String, String>{
        'ok': 'false',
        'message': msg ?? 'Échec de l\u2019envoi — vérifiez la connexion',
      };
    } catch (_) {
      return const <String, String>{
        'ok': 'false',
        'message': 'Échec de l\u2019envoi — vérifiez la connexion',
      };
    }
  }

  // ⭐ 2026-12-18 — parité web complète de l'onglet WhatsApp : catalogue de
  //    plans + recharge, abonnement en ligne (FedaPay), OTP manuel, historique
  //    de consommation, paiements/reçus, sync Meta, repli email, préférences.

  /// GET /settings/whatsapp/plans — catalogue { plans, billingCycle }.
  Future<Map<String, dynamic>?> whatsappPlans() async =>
      _asMap(await _getRaw('/settings/whatsapp/plans'));

  /// GET /settings/whatsapp/preferences.
  Future<Map<String, dynamic>?> whatsappPreferences() async =>
      _asMap(await _getRaw('/settings/whatsapp/preferences'));

  /// GET /settings/whatsapp/history?page=&pageSize= — journal d'envoi.
  Future<List<Map<String, dynamic>>> whatsappHistory({int page = 1, int pageSize = 15}) async =>
      _asMapList(await _getRaw('/settings/whatsapp/history',
          query: <String, dynamic>{'page': '$page', 'pageSize': '$pageSize'}));

  /// GET /settings/whatsapp/payments — paiements/reçus.
  Future<List<Map<String, dynamic>>> whatsappPayments() async =>
      _asMapList(await _getRaw('/settings/whatsapp/payments'));

  /// POST /settings/whatsapp/online-payment — lien FedaPay
  /// { type: PLAN|TOPUP, planId?, billingCycle? } → { paymentUrl }.
  Future<Map<String, dynamic>?> createWhatsappOnlinePayment(Map<String, dynamic> body) =>
      _postMap('/settings/whatsapp/online-payment', body);

  /// GET /settings/whatsapp/payments/:reference/status.
  Future<Map<String, dynamic>?> whatsappPaymentStatus(String reference) async =>
      _asMap(await _getRaw('/settings/whatsapp/payments/$reference/status'));

  /// POST /settings/whatsapp/manual-payment/request-otp — paiement OTP.
  Future<Map<String, dynamic>?> requestWhatsappOtp(Map<String, dynamic> body) =>
      _postMap('/settings/whatsapp/manual-payment/request-otp', body);

  /// POST /settings/whatsapp/manual-payment/verify-otp — { reference, code }.
  Future<Map<String, dynamic>?> verifyWhatsappOtp(Map<String, dynamic> body) =>
      _postMap('/settings/whatsapp/manual-payment/verify-otp', body);

  /// POST /settings/whatsapp/email-fallback — { enabled }.
  Future<bool> setWhatsappEmailFallback(bool enabled) => _action(() =>
      _dio.post<dynamic>('/settings/whatsapp/email-fallback',
          data: <String, dynamic>{'enabled': enabled}));

  /// POST /settings/whatsapp/sync-templates — sync statuts Meta.
  Future<Map<String, dynamic>?> syncWhatsappTemplates() async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
          '/settings/whatsapp/sync-templates', data: <String, dynamic>{});
      return _asMap(res.data);
    } catch (_) {
      return null;
    }
  }

  // ── Facturation ───────────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> billing() async =>
      _asMap(await _getRaw('/settings/billing'));

  Future<Map<String, dynamic>?> billingSummary() async =>
      _asMap(await _getRaw('/settings/billing/summary'));

  Future<List<Map<String, dynamic>>> billingPlans() async =>
      _asMapList(await _getRaw('/settings/billing/plans'));

  Future<List<Map<String, dynamic>>> billingInvoices({int limit = 10}) async {
    final dynamic data = await _getRaw('/settings/billing/invoices',
        query: <String, dynamic>{'limit': '$limit'});
    return _asMapList(data);
  }

  Future<bool> updateBilling(Map<String, dynamic> body) =>
      _action(() => _dio.put<dynamic>('/settings/billing', data: body));

  Future<bool> changePlan(String planCode) => _action(() =>
      _dio.post<dynamic>('/settings/billing/change-plan',
          data: <String, dynamic>{'planCode': planCode}));

  // ── Sécurité ──────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> security() async =>
      _asMap(await _getRaw('/settings/security'));

  Future<bool> saveSecurity(Map<String, dynamic> body) =>
      _action(() => _dio.put<dynamic>('/settings/security', data: body));

  // ── Appareils autorisés ───────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> connectedDevices() async =>
      _asMapList(await _getRaw('/auth/devices/connected'));

  Future<List<Map<String, dynamic>>> loginHistory({int page = 1, int limit = 20}) async {
    final dynamic data = await _getRaw('/auth/devices/login-history',
        query: <String, dynamic>{'page': '$page', 'limit': '$limit'});
    return _asMapList(data);
  }

  Future<bool> approveDevice(String deviceId) => _action(
      () => _dio.post<dynamic>('/auth/devices/$deviceId/approve'));

  Future<bool> revokeDevice(String deviceId) =>
      _action(() => _dio.delete<dynamic>('/auth/devices/$deviceId'));

  // ── Helpers privés ────────────────────────────────────────────────────────

  Future<bool> _action(Future<dynamic> Function() call,
      {Duration timeout = const Duration(seconds: 30)}) async {
    try {
      await call().timeout(timeout);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> _postMap(String path,
      [Map<String, dynamic> body = const <String, dynamic>{}]) async {
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>(path, data: body)
          .timeout(const Duration(seconds: 40));
      return _asMap(res.data);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _putMap(String path,
      [Map<String, dynamic> body = const <String, dynamic>{}]) async {
    try {
      final Response<dynamic> res = await _dio
          .put<dynamic>(path, data: body)
          .timeout(const Duration(seconds: 40));
      return _asMap(res.data);
    } catch (_) {
      return null;
    }
  }

  Future<dynamic> _getRaw(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        path,
        queryParameters: _clean(query),
      );
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}
