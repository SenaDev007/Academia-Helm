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
