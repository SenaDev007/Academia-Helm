import 'package:dio/dio.dart';

// ⭐ Standard national des noms (consigne promoteur 2026-12-12) :
//    NOM en MAJUSCULES + prénom à majuscule initiale — partout.
import '../../../shared/format/name_format.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du module Vie Scolaire — appelle les MÊMES endpoints NestJS que
// le web (`discipline/conduct/rules`, `discipline/conduct/sanctions`,
// `discipline/conduct/settings`, `classes`, `students`).
// Lectures : deux familles —
//   • variantes LENIENTES (rules / sanctions / conductSettings /
//     secondaryClasses / studentsByClass) : échec silencieux par appel
//     (section vide), comme le web ;
//   • variantes STRICTES (*Strict) : lèvent en cas d'échec réseau — utilisées
//     par les onglets pour l'UI « données collantes + bandeau Réessayer »
//     (un GET en échec ne doit JAMAIS remplacer des données affichées par []).
// Pagination (parité web /api/all-classes) : /classes et /students sont
// paginés côté serveur — on boucle les pages au lieu de ne lire que la 1re.
// Écritures (CRUD complet mobile) : POST/PUT rules, POST/DELETE sanctions,
// PUT settings — via [_action], true si 200/201, false sinon (snackbar
// générique côté UI, même contrat que les autres repositories).
// ═══════════════════════════════════════════════════════════════════════════

/// Règle du barème des fautes (GET /discipline/conduct/rules) —
/// miroir DisciplineRule du web.
class DiscRule {
  final String id;
  final String name;
  final String? description;
  final num hoursPenalty;
  final num pointsDeducted;
  final String severity;
  final bool isActive;

  const DiscRule({
    required this.id,
    required this.name,
    this.description,
    required this.hoursPenalty,
    required this.pointsDeducted,
    required this.severity,
    required this.isActive,
  });

  factory DiscRule.fromJson(Map<String, dynamic> json) => DiscRule(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['faultName']) ?? 'Faute',
        description: _s(json['description']),
        hoursPenalty: _n(json['hours_penalty'] ?? json['hoursPenalty']),
        pointsDeducted: _n(json['points_deducted'] ?? json['pointsDeducted']),
        severity: _s(json['severity']) ?? 'MINOR',
        isActive: json['isActive'] is bool ? json['isActive'] as bool : true,
      );
}

/// Sanction (GET /discipline/conduct/sanctions) — miroir Sanction du web.
class DiscSanction {
  final String id;
  final String studentId;
  final String? studentName;
  final String? className;
  final String faultName;
  final num hoursAttributed;
  final num pointsDeducted;
  final String? sanctionDate;
  final String status;
  final String? comment;
  final String? notificationStatus;
  final String? parentNotifiedAt;

  /// Canaux de notification parent (miroir `notificationChannels` du web) :
  /// statut WhatsApp / SMS + événement ('created' | 'cancelled').
  final Map<String, String?> notificationChannels;

  const DiscSanction({
    required this.id,
    required this.studentId,
    this.studentName,
    this.className,
    required this.faultName,
    required this.hoursAttributed,
    required this.pointsDeducted,
    this.sanctionDate,
    required this.status,
    this.comment,
    this.notificationStatus,
    this.parentNotifiedAt,
    this.notificationChannels = const <String, String?>{},
  });

  bool get isActive => status.toUpperCase() == 'ACTIVE';

  /// Résumé lisible des canaux de notification (miroir du tooltip web
  /// `NotificationBadge` : « WhatsApp: X | SMS: Y · Création/Annulation »).
  String get notificationChannelsLabel {
    final String? wa = notificationChannels['whatsapp'];
    final String? sms = notificationChannels['sms'];
    final String? event = notificationChannels['event'];
    final bool waEmpty = wa == null || wa.isEmpty;
    final bool smsEmpty = sms == null || sms.isEmpty;
    final bool eventEmpty = event == null || event.isEmpty;
    if (waEmpty && smsEmpty && eventEmpty) return '';
    final String eventPart =
        eventEmpty ? '' : (event == 'created' ? ' · Création' : ' · Annulation');
    return 'WhatsApp: ${waEmpty ? '—' : wa} | SMS: ${smsEmpty ? '—' : sms}$eventPart';
  }

  factory DiscSanction.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> channels =
        json['notificationChannels'] is Map<String, dynamic>
            ? json['notificationChannels'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return DiscSanction(
      id: _s(json['id']) ?? '',
      studentId: _s(json['studentId'] ?? json['student']?['id']) ?? '',
      studentName: _s(json['studentName'] ??
          '${json['student']?['lastName'] ?? ''} ${json['student']?['firstName'] ?? ''}'.trim()),
      className: _s(json['className'] ?? json['class']?['name']),
      faultName: _s(json['fault_name'] ?? json['faultName']) ?? 'Faute',
      hoursAttributed:
          _n(json['hours_attributed'] ?? json['hoursAttributed']),
      pointsDeducted: _n(json['points_deducted'] ?? json['pointsDeducted']),
      sanctionDate:
          _s(json['sanction_date'] ?? json['sanctionDate'] ?? json['createdAt']),
      // ⭐ Normalisation de la casse (backend/web : 'ACTIVE' vs 'active') —
      //    sinon les compteurs de conduite restent vides malgré des
      //    sanctions présentes.
      status: (_s(json['status']) ?? 'ACTIVE').toUpperCase(),
      comment: _s(json['comment']),
      notificationStatus: _s(json['notificationStatus']),
      parentNotifiedAt: _s(json['parentNotifiedAt']),
      notificationChannels: <String, String?>{
        'whatsapp': _s(channels['whatsapp']),
        'sms': _s(channels['sms']),
        'event': _s(channels['event']),
      },
    );
  }
}

/// Classe secondaire (GET /classes → filtre schoolLevel.code == SECONDAIRE,
/// comme le web listSecondaryClasses).
class DiscClass {
  final String id;
  final String name;
  final String? levelCode;
  final String? levelName;
  final String? schoolLevelId;

  const DiscClass({
    required this.id,
    required this.name,
    this.levelCode,
    this.levelName,
    this.schoolLevelId,
  });

  factory DiscClass.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level =
        json['schoolLevel'] is Map<String, dynamic> ? json['schoolLevel'] as Map<String, dynamic> : const {};
    return DiscClass(
      id: _s(json['id']) ?? '',
      name: _s(json['name'] ?? json['label']) ?? 'Classe',
      levelCode: _s(level['code'] ?? json['levelCode']),
      levelName: _s(level['name'] ?? json['levelName']),
      schoolLevelId: _s(json['schoolLevelId']),
    );
  }
}

/// Élève d'une classe (GET /students?classId=&academicYearId=).
class DiscStudent {
  final String id;
  final String firstName;
  final String lastName;
  final String? matricule;

  const DiscStudent({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.matricule,
  });

  // ⭐ « NOM Prénom » — standard national des noms (consigne promoteur).
  String get fullName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);

  factory DiscStudent.fromJson(Map<String, dynamic> json) => DiscStudent(
        id: _s(json['id']) ?? '',
        firstName: _s(json['firstName']) ?? '',
        lastName: _s(json['lastName']) ?? '',
        matricule: _s(json['matricule']),
      );
}

/// Paramètres du compteur de conduite
/// (GET /discipline/conduct/settings) — miroir ConductSettings du web.
class DiscConductSettings {
  final int conductReference;
  final int criticalThreshold;

  const DiscConductSettings({
    required this.conductReference,
    required this.criticalThreshold,
  });

  /// Défauts quand aucune configuration — MÊMES VALEURS QUE LE WEB
  /// (DisciplineWorkspace.tsx useDisciplineData : conduct_reference: 17,
  /// critical_threshold: 5).
  const DiscConductSettings.defaults()
      : conductReference = 17,
        criticalThreshold = 5;

  factory DiscConductSettings.fromJson(Map<String, dynamic> json) =>
      DiscConductSettings(
        conductReference: _i(json['conduct_reference'] ?? json['conductReference']),
        criticalThreshold:
            _i(json['critical_threshold'] ?? json['criticalThreshold']),
      );
}

/// Compteur de conduite d'un élève (calcul client — même algorithme que le
/// web ConductTab : somme des points déduits des sanctions ACTIVES).
class DiscConductRow {
  final String studentId;
  final String? studentName;
  final String? className;
  final int totalDeducted;
  final int reference;

  const DiscConductRow({
    required this.studentId,
    this.studentName,
    this.className,
    required this.totalDeducted,
    required this.reference,
  });

  int get conductFinal =>
      (reference - totalDeducted).clamp(0, reference).toInt();
}

// ─── Helpers partagés ────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num _n(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

int _i(dynamic v) => _n(v).toInt();

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['results'] as List<dynamic>? ??
              data['students'] as List<dynamic>? ??
              data['rules'] as List<dynamic>? ??
              data['sanctions'] as List<dynamic>? ??
              data['classes'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class DisciplineRepository {
  DisciplineRepository(this._dio);

  final Dio _dio;

  // ── Pagination (parité web /api/all-classes route.ts : PAGE_SIZE=100,
  //    MAX_PAGES=20) ──
  //    • /classes : PaginationDto backend (limit Max(100), page dès 1) →
  //      réponse { data, pagination: { hasNext, totalPages… } }.
  //    • /students : students-prisma.service.ts → pageSize =
  //      Math.min(limit || 50, 200) — DÉFAUT 50 qui tronquait les grandes
  //      classes ; on demande explicitement 200 (max serveur) et on pagine.
  static const int _kClassesPageSize = 100;
  static const int _kClassesMaxPages = 20;
  static const int _kStudentsPageSize = 200;
  static const int _kStudentsMaxPages = 10;

  // ── Barème des fautes ──
  Future<List<DiscRule>> rules(String yearId, {String? schoolLevelId}) async {
    try {
      return await rulesStrict(yearId, schoolLevelId: schoolLevelId);
    } catch (_) {
      return const <DiscRule>[];
    }
  }

  /// Variante STRICTE — lève en cas d'échec réseau (au lieu de renvoyer []).
  Future<List<DiscRule>> rulesStrict(String yearId,
      {String? schoolLevelId}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRawStrict(
        '/discipline/conduct/rules',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'schoolLevelId': schoolLevelId,
        }));
    return rows.map(DiscRule.fromJson).toList();
  }

  // ── Sanctions ──
  Future<List<DiscSanction>> sanctions(String yearId,
      {String? schoolLevelId}) async {
    try {
      return await sanctionsStrict(yearId, schoolLevelId: schoolLevelId);
    } catch (_) {
      return const <DiscSanction>[];
    }
  }

  /// Variante STRICTE — lève en cas d'échec réseau (au lieu de renvoyer []).
  Future<List<DiscSanction>> sanctionsStrict(String yearId,
      {String? schoolLevelId}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRawStrict(
        '/discipline/conduct/sanctions',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'schoolLevelId': schoolLevelId,
        }));
    return rows.map(DiscSanction.fromJson).toList();
  }

  // ── Paramètres conduite ──
  Future<DiscConductSettings> conductSettings(String yearId) async {
    try {
      return await conductSettingsStrict(yearId);
    } catch (_) {
      return const DiscConductSettings.defaults();
    }
  }

  /// Variante STRICTE — lève en cas d'échec réseau (au lieu des défauts).
  Future<DiscConductSettings> conductSettingsStrict(String yearId) async {
    final dynamic data = await _getRawStrict('/discipline/conduct/settings',
        query: <String, dynamic>{'academicYearId': yearId});
    return data is Map<String, dynamic>
        ? DiscConductSettings.fromJson(data)
        : const DiscConductSettings.defaults();
  }

  // ── Classes secondaires (pagination complète + filtre SECONDAIRE) ──
  //    ⭐ FIX : avant, un SEUL GET page 1 (limit=100 sans page) — les écoles
  //    de plus de 100 classes perdaient toutes les classes au-delà (le web
  //    BFF /api/all-classes pagine jusqu'à 20 pages). Même pagination ici.
  Future<List<DiscClass>> secondaryClasses(String yearId) async {
    try {
      return await secondaryClassesStrict(yearId);
    } catch (_) {
      return const <DiscClass>[];
    }
  }

  /// Variante STRICTE — lève en cas d'échec réseau (au lieu de renvoyer []).
  Future<List<DiscClass>> secondaryClassesStrict(String yearId) async {
    final List<Map<String, dynamic>> rows = await _allClassRows(yearId);
    return rows
        .map(DiscClass.fromJson)
        .where((DiscClass c) => c.levelCode == 'SECONDAIRE')
        .toList();
  }

  /// Toutes les classes du tenant, TOUTES pages confondues (parité web
  /// /api/all-classes route.ts : 20 pages max, dédoublonnage par id,
  /// arrêt sur page incomplète ou pagination.hasNext=false).
  Future<List<Map<String, dynamic>>> _allClassRows(String yearId) async {
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
    final Set<String> seen = <String>{};
    for (int page = 1; page <= _kClassesMaxPages; page++) {
      final dynamic data = await _getRawStrict('/classes',
          query: <String, dynamic>{
            'academicYearId': yearId,
            'limit': _kClassesPageSize,
            'page': page,
          });
      final List<Map<String, dynamic>> rows = _asMapList(data);
      for (final Map<String, dynamic> r in rows) {
        final String? id = _s(r['id']);
        if (id == null || !seen.add(id)) continue;
        out.add(r);
      }
      // Fin de liste : page incomplète ou enveloppe paginée sans suite.
      if (rows.length < _kClassesPageSize || !_hasNextPage(data, page)) break;
    }
    return out;
  }

  // ── Élèves d'une classe (chargés à la demande) ──
  //    ⭐ FIX : sans `limit`, /students ne renvoie que 50 élèves (défaut
  //    backend) — les grandes classes étaient TRONQUÉES silencieusement.
  //    On demande 200 (max serveur Math.min(limit, 200)) et on pagine.
  Future<List<DiscStudent>> studentsByClass(
      String classId, String yearId) async {
    try {
      return await studentsByClassStrict(classId, yearId);
    } catch (_) {
      return const <DiscStudent>[];
    }
  }

  /// Variante STRICTE — lève en cas d'échec réseau (au lieu de renvoyer []).
  Future<List<DiscStudent>> studentsByClassStrict(
      String classId, String yearId) async {
    final List<DiscStudent> out = <DiscStudent>[];
    final Set<String> seen = <String>{};
    for (int page = 1; page <= _kStudentsMaxPages; page++) {
      final dynamic data = await _getRawStrict('/students',
          query: <String, dynamic>{
            'classId': classId,
            'academicYearId': yearId,
            'limit': _kStudentsPageSize,
            'page': page,
          });
      final List<Map<String, dynamic>> rows = _asMapList(data);
      for (final Map<String, dynamic> r in rows) {
        final String? id = _s(r['id']);
        if (id == null || !seen.add(id)) continue;
        out.add(DiscStudent.fromJson(r));
      }
      // Fin de liste : page incomplète ou enveloppe paginée sans suite.
      if (rows.length < _kStudentsPageSize || !_hasNextPage(data, page)) {
        break;
      }
    }
    return out;
  }

  // ── Écritures (CRUD complet — mêmes endpoints que le web) ──

  /// Création d'une règle du barème — POST /discipline/conduct/rules.
  Future<bool> createRule({
    required String name,
    String? description,
    required num hoursPenalty,
    required num pointsDeducted,
    required String severity,
  }) =>
      _action(() => _dio.post<dynamic>('/discipline/conduct/rules',
          data: <String, dynamic>{
            'name': name,
            'description': description,
            'hours_penalty': hoursPenalty,
            'points_deducted': pointsDeducted,
            'severity': severity,
          }));

  /// Mise à jour d'une règle — PUT /discipline/conduct/rules.
  /// Payload partiel possible (ex: {id, isActive:false} pour la suppression,
  /// comme le web). Le sheet d'édition renvoie toujours isActive:true.
  Future<bool> updateRule({
    required String id,
    String? name,
    String? description,
    num? hoursPenalty,
    num? pointsDeducted,
    String? severity,
    bool? isActive,
  }) =>
      _action(() => _dio.put<dynamic>('/discipline/conduct/rules',
          data: <String, dynamic>{
            'id': id,
            if (name != null) 'name': name,
            if (description != null) 'description': description,
            if (hoursPenalty != null) 'hours_penalty': hoursPenalty,
            if (pointsDeducted != null) 'points_deducted': pointsDeducted,
            if (severity != null) 'severity': severity,
            if (isActive != null) 'isActive': isActive,
          }));

  /// Création d'une sanction — POST /discipline/conduct/sanctions.
  /// [ruleId] null = faute personnalisée ; [schoolLevelId] et [comment]
  /// peuvent être null (comportement identique au web).
  Future<bool> createSanction({
    required String studentId,
    String? ruleId,
    required String faultName,
    required num hoursAttributed,
    required num pointsDeducted,
    required String academicYearId,
    String? schoolLevelId,
    String? comment,
  }) =>
      _action(() => _dio.post<dynamic>('/discipline/conduct/sanctions',
          data: <String, dynamic>{
            'studentId': studentId,
            'ruleId': ruleId,
            'faultName': faultName,
            'hoursAttributed': hoursAttributed,
            'pointsDeducted': pointsDeducted,
            'academicYearId': academicYearId,
            'schoolLevelId': schoolLevelId,
            'comment': comment,
          }));

  /// Annulation d'une sanction (rembourse les points au compteur de conduite)
  /// — DELETE /discipline/conduct/sanctions/:id avec body {reason}.
  Future<bool> cancelSanction(String id, String reason) => _action(() =>
      _dio.delete<dynamic>('/discipline/conduct/sanctions/$id',
          data: <String, dynamic>{'reason': reason}));

  /// Sauvegarde des paramètres du compteur de conduite
  /// — PUT /discipline/conduct/settings.
  Future<bool> updateConductSettings({
    required String academicYearId,
    String? schoolLevelId,
    required num conductReference,
    required num criticalThreshold,
  }) =>
      _action(() => _dio.put<dynamic>('/discipline/conduct/settings',
          data: <String, dynamic>{
            'academicYearId': academicYearId,
            'schoolLevelId': schoolLevelId,
            'conduct_reference': conductReference,
            'critical_threshold': criticalThreshold,
          }));

  // ── Helpers privés ──

  /// Exécute un appel d'écriture — true si 200/201, false sinon
  /// (même contrat que `_action` des autres repositories).
  Future<bool> _action(Future<dynamic> Function() call,
      {Duration timeout = const Duration(seconds: 30)}) async {
    try {
      await call().timeout(timeout);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// GET strict — lève en cas d'échec (au lieu de renvoyer null) : les
  /// variantes *Strict des lectures s'appuient dessus pour signaler l'erreur
  /// à l'UI (bandeau Réessayer) sans jamais effacer les données affichées.
  Future<dynamic> _getRawStrict(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    final Response<dynamic> res = await _dio.get<dynamic>(
      path,
      queryParameters: _clean(query),
    );
    return res.data;
  }

  /// true si l'enveloppe paginée backend annonce une page suivante
  /// (hasNext booléen, sinon totalPages ; absence d'enveloppe → true —
  /// l'arrêt « page incomplète » termine la boucle).
  bool _hasNextPage(dynamic data, int page) {
    if (data is! Map) return true;
    final dynamic p = data['pagination'];
    if (p is! Map) return true;
    final dynamic hasNext = p['hasNext'];
    if (hasNext is bool) return hasNext;
    final dynamic totalPages = p['totalPages'];
    if (totalPages is num) return page < totalPages.toInt();
    return true;
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}
