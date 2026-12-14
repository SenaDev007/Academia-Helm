import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « Collaborateurs avancés » — parité web (ContractsWorkspace,
// OnboardingWizard, fiche staff/[id], Historique, Organigramme).
//   • GET  /hr/contracts/alerts                    — alertes de conformité
//   • GET  /hr/contracts/staff/:id/cdd-chain       — chaîne CDD du personnel
//   • POST /hr/contracts/:id/renew                 — renouveler un CDD
//   • POST /hr/contracts/:id/close-cdd             — clôturer + indemnité 6 %
//   • POST /hr/contracts/:id/requalify             — requalification vacataire
//   • POST /hr/contracts/:id/generate-pdf          — générer le PDF (pdfUrl)
//   • GET  /hr/contracts/:id/pdf                   — PDF du contrat (octets)
//   • GET  /hr/evaluations · /hr/evaluations/trainings — historique
//   • GET  /hr/staff/:id · /hr/staff/:id/documents — fiche enrichie
//   • POST /hr/staff/:id/upload-document (+ validate)
//   • POST /hr/staff/sync-departments              — organigramme
//   • POST /hr/staff (ONBOARDING_DRAFT) + PUT staff/:id — wizard étapes 1-2
//   • POST /hr/staff/:id/upload-document           — wizard étape 3
//   • POST /hr/contracts (+ GET/DELETE)            — wizard étape 4
//   • POST /hr/contracts/:id/sign-manual           — wizard étape 6
//   • POST /hr/contracts/onboarding/complete|abort — finalisation / abandon
// Échec silencieux en LECTURE (null / liste vide), [ApiException] FR en
// ÉCRITURE — même contrat que HrRepository.
// ═══════════════════════════════════════════════════════════════════════════

/// Alerte de conformité contrats (GET /hr/contracts/alerts — §8 CDC).
class HrContractAlert {
  final String kind;
  final String severity; // critique | avertissement | info
  final String? staffId;
  final String? contractId;
  final String title;
  final String message;
  final String? action; // REQUALIFIER | CLOTURER | RENOUVELER | TRANSFORMER_CDI

  const HrContractAlert({
    required this.kind,
    required this.severity,
    this.staffId,
    this.contractId,
    required this.title,
    required this.message,
    this.action,
  });

  factory HrContractAlert.fromJson(Map<String, dynamic> json) => HrContractAlert(
        kind: s(json['kind']) ?? '',
        severity: s(json['severity']) ?? 'info',
        staffId: s(json['staffId']),
        contractId: s(json['contractId']),
        title: s(json['title']) ?? 'Alerte de conformité',
        message: s(json['message']) ?? '',
        action: s(json['action']),
      );
}

/// Chaîne CDD d'un personnel (GET /hr/contracts/staff/:id/cdd-chain).
class HrCddChainInfo {
  final String? staffId;
  final num seuilMois;
  final bool depasseSeuil;
  final int chainCount;
  final int renouvellements;
  final num dureeCumuleeMois;
  final Map<String, dynamic>? activeChain;

  const HrCddChainInfo({
    this.staffId,
    required this.seuilMois,
    required this.depasseSeuil,
    required this.chainCount,
    required this.renouvellements,
    required this.dureeCumuleeMois,
    this.activeChain,
  });

  factory HrCddChainInfo.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> active =
        json['activeChain'] is Map<String, dynamic>
            ? json['activeChain'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final List<Map<String, dynamic>> chains = asMapList(json['chains']);
    return HrCddChainInfo(
      staffId: s(json['staffId']),
      seuilMois: n(json['seuilMois']),
      depasseSeuil: json['depasseSeuil'] == true,
      chainCount: chains.length,
      renouvellements: i(active['renouvellements']),
      dureeCumuleeMois: n(active['dureeCumuleeMois']),
      activeChain: active.isEmpty ? null : active,
    );
  }
}

/// Évaluation du personnel (GET /hr/evaluations — historique).
class HrEvaluationItem {
  final String id;
  final String? staffId;
  final String? staffName;
  final num? score;
  final String? comments;
  final String? createdAt;
  final String? evaluatorName;

  const HrEvaluationItem({
    required this.id,
    this.staffId,
    this.staffName,
    this.score,
    this.comments,
    this.createdAt,
    this.evaluatorName,
  });

  factory HrEvaluationItem.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> evaluator =
        json['evaluator'] is Map<String, dynamic>
            ? json['evaluator'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return HrEvaluationItem(
      id: s(json['id']) ?? '',
      staffId: s(staff['id'] ?? json['staffId']),
      staffName: s('${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'.trim()) ??
          s(json['staffName']),
      score: json['score'] == null ? null : n(json['score']),
      comments: s(json['comments']),
      createdAt: s(json['createdAt']),
      evaluatorName: s('${evaluator['firstName'] ?? ''} ${evaluator['lastName'] ?? ''}'.trim()),
    );
  }
}

/// Formation suivie (GET /hr/evaluations/trainings — historique).
class HrTrainingItem {
  final String id;
  final String? staffId;
  final String? staffName;
  final String? title;
  final String? provider;
  final String? dateCompleted;
  final String? description;

  const HrTrainingItem({
    required this.id,
    this.staffId,
    this.staffName,
    this.title,
    this.provider,
    this.dateCompleted,
    this.description,
  });

  factory HrTrainingItem.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    return HrTrainingItem(
      id: s(json['id']) ?? '',
      staffId: s(staff['id'] ?? json['staffId']),
      staffName: s('${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'.trim()) ??
          s(json['staffName']),
      title: s(json['title']),
      provider: s(json['provider']),
      dateCompleted: s(json['dateCompleted']),
      description: s(json['description']),
    );
  }
}

/// Entrée d'historique fusionnée (contrats + évaluations + formations) —
/// miroir historyEntries de CollaboratorsWorkspace.tsx.
class HrHistoryEntry {
  final String type; // contract | evaluation | training
  final String staffName;
  final String action;
  final String? dateISO;
  final String? details;

  const HrHistoryEntry({
    required this.type,
    required this.staffName,
    required this.action,
    this.dateISO,
    this.details,
  });
}

/// Document du personnel (GET /hr/staff/:id/documents — grouped).
class HrStaffDocument {
  final String id;
  final String? documentType;
  final String? fileName;
  final String? category;
  final String validationStatus; // PENDING | VALIDATED | REJECTED
  final String? mimeType;
  final String? createdAt;

  const HrStaffDocument({
    required this.id,
    this.documentType,
    this.fileName,
    this.category,
    required this.validationStatus,
    this.mimeType,
    this.createdAt,
  });

  factory HrStaffDocument.fromJson(Map<String, dynamic> json) => HrStaffDocument(
        id: s(json['id']) ?? '',
        documentType: s(json['documentType'] ?? json['type']),
        fileName: s(json['fileName'] ?? json['name']),
        category: s(json['category']),
        validationStatus: (s(json['validationStatus'] ?? json['status']) ?? 'PENDING').toUpperCase(),
        mimeType: s(json['mimeType']),
        createdAt: s(json['createdAt']),
      );
}

// ─── Helpers partagés (style hr_repository.dart) ────────────────────────────

String? s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num n(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

int i(dynamic v) => n(v).toInt();

List<Map<String, dynamic>> asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['results'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class HrCollaboratorsApi {
  HrCollaboratorsApi(this._dio);

  final Dio _dio;

  // ════════════════════════════════════════════════════════════════════════
  // LECTURES (échec silencieux — section vide comme le web)
  // ════════════════════════════════════════════════════════════════════════

  /// Alertes de conformité contrats (§8 — CDD expirés, durées cumulées,
  /// renouvellements dépassés, dossiers à requalifier).
  Future<List<HrContractAlert>> contractAlerts(String tenantId) async {
    final dynamic data = await _getRaw('/hr/contracts/alerts',
        query: <String, dynamic>{'tenantId': tenantId});
    return asMapList(data).map(HrContractAlert.fromJson).toList();
  }

  /// Chaîne CDD du personnel (compteur renouvellements + durée cumulée).
  Future<HrCddChainInfo?> cddChain(String tenantId, String staffId) async {
    final dynamic data = await _getRaw('/hr/contracts/staff/$staffId/cdd-chain',
        query: <String, dynamic>{'tenantId': tenantId});
    return data is Map<String, dynamic> ? HrCddChainInfo.fromJson(data) : null;
  }

  /// Évaluations du personnel (historique — GET /hr/evaluations).
  Future<List<HrEvaluationItem>> evaluations(String tenantId) async {
    final dynamic data = await _getRaw('/hr/evaluations',
        query: <String, dynamic>{'tenantId': tenantId});
    return asMapList(data).map(HrEvaluationItem.fromJson).toList();
  }

  /// Formations du personnel (historique — GET /hr/evaluations/trainings).
  Future<List<HrTrainingItem>> trainings(String tenantId) async {
    final dynamic data = await _getRaw('/hr/evaluations/trainings',
        query: <String, dynamic>{'tenantId': tenantId});
    return asMapList(data).map(HrTrainingItem.fromJson).toList();
  }

  /// Fiche détaillée (GET /hr/staff/:id — contracts + evaluations + trainings).
  Future<Map<String, dynamic>?> staffDetail(String tenantId, String staffId) =>
      _get('/hr/staff/$staffId', query: <String, dynamic>{'tenantId': tenantId});

  /// Documents du personnel groupés (GET /hr/staff/:id/documents).
  Future<List<HrStaffDocument>> staffDocuments(
      String tenantId, String staffId) async {
    final dynamic data = await _getRaw('/hr/staff/$staffId/documents',
        query: <String, dynamic>{'tenantId': tenantId});
    List<Map<String, dynamic>> rows = asMapList(data);
    if (rows.isEmpty && data is Map<String, dynamic> && data['grouped'] is Map) {
      // Réponse { grouped: { CATEGORIE: [docs] } } — aplatissement local.
      final Map<dynamic, dynamic> grouped =
          data['grouped'] as Map<dynamic, dynamic>;
      for (final dynamic cat in grouped.keys) {
        final List<Map<String, dynamic>> docs = asMapList(grouped[cat]);
        rows = rows.isEmpty
            ? docs.map((Map<String, dynamic> d) =>
                <String, dynamic>{...d, 'category': '$cat'}).toList()
            : rows;
      }
    }
    return rows.map(HrStaffDocument.fromJson).toList();
  }

  // ════════════════════════════════════════════════════════════════════════
  // ÉCRITURES ([ApiException] FR — comme HrRepository)
  // ════════════════════════════════════════════════════════════════════════

  /// POST /hr/contracts/:id/renew — renouvelle un CDD (chaîne conservée).
  /// Réponse : { contract, chain, seuilMois, depasseSeuil, alerte }.
  Future<Map<String, dynamic>?> renewCdd(
    String tenantId,
    String contractId, {
    required String startDate,
    required String endDate,
    required String cddMotif,
  }) =>
      _write('POST', '/hr/contracts/$contractId/renew',
          <String, dynamic>{
            'startDate': startDate,
            'endDate': endDate,
            'cddMotif': cddMotif,
          },
          <String, dynamic>{'tenantId': tenantId});

  /// POST /hr/contracts/:id/close-cdd — clôture le CDD à son terme et
  /// enregistre l'indemnité de fin de contrat (taux paramétrable, défaut 6 %).
  Future<Map<String, dynamic>?> closeCdd(
    String tenantId,
    String contractId, {
    String? note,
    num? remunerationBruteOverride,
    num? montantAjuste,
  }) =>
      _write('POST', '/hr/contracts/$contractId/close-cdd', <String, dynamic>{
        if (note != null && note.isNotEmpty) 'note': note,
        if (remunerationBruteOverride != null)
          'remunerationBruteOverride': remunerationBruteOverride,
        if (montantAjuste != null) 'montantAjuste': montantAjuste,
      }, <String, dynamic>{'tenantId': tenantId});

  /// POST /hr/contracts/:id/requalify — requalification d'un dossier vacataire.
  Future<Map<String, dynamic>?> requalify(
    String tenantId,
    String contractId, {
    required String newContractType,
    required String statutContractuel,
    required String justification,
    String? endDate,
    String? cddMotif,
    num? baseSalary,
  }) =>
      _write('POST', '/hr/contracts/$contractId/requalify', <String, dynamic>{
        'newContractType': newContractType,
        'statutContractuel': statutContractuel,
        'justification': justification,
        if (endDate != null && endDate.isNotEmpty) 'endDate': endDate,
        if (cddMotif != null && cddMotif.isNotEmpty) 'cddMotif': cddMotif,
        if (baseSalary != null) 'baseSalary': baseSalary,
      }, <String, dynamic>{'tenantId': tenantId});

  /// POST /hr/staff/sync-departments — synchronisation des départements
  /// (organigramme, miroir bouton web « Synchroniser les départements »).
  Future<Map<String, dynamic>?> syncDepartments(String tenantId) =>
      _write('POST', '/hr/staff/sync-departments', null,
          <String, dynamic>{'tenantId': tenantId});

  // ── Wizard d'onboarding (miroir OnboardingWizard.tsx) ──

  /// POST /hr/staff — brouillon d'embauche (statut ONBOARDING_DRAFT, étape 1).
  Future<Map<String, dynamic>?> createOnboardingDraft(
    String tenantId,
    Map<String, dynamic> identity,
  ) =>
      _write('POST', '/hr/staff',
          <String, dynamic>{...identity, 'status': 'ONBOARDING_DRAFT'},
          <String, dynamic>{'tenantId': tenantId});

  /// PUT /hr/staff/:id — étapes 1 (reprise) et 2 (emploi).
  Future<Map<String, dynamic>?> updateStaff(String staffId, Map<String, dynamic> payload) =>
      _write('PUT', '/hr/staff/$staffId', payload);

  /// POST /hr/staff/:id/upload-document — étape 3 (data URL, sans multipart).
  Future<Map<String, dynamic>?> uploadDocument(
    String tenantId,
    String staffId, {
    required String documentType,
    required String fileName,
    required String fileDataUrl,
    required String mimeType,
    int? fileSize,
  }) =>
      _write('POST', '/hr/staff/$staffId/upload-document', <String, dynamic>{
        'documentType': documentType,
        'fileName': fileName,
        'fileDataUrl': fileDataUrl,
        'mimeType': mimeType,
        if (fileSize != null) 'fileSize': fileSize,
      }, <String, dynamic>{'tenantId': tenantId});

  /// PUT /hr/staff/:id/documents/:docId/validate — validation d'un document.
  Future<Map<String, dynamic>?> validateDocument(
    String tenantId,
    String staffId,
    String docId, {
    required String validationStatus, // VALIDATED | REJECTED
  }) =>
      _write(
          'PUT',
          '/hr/staff/$staffId/documents/$docId/validate',
          <String, dynamic>{'validationStatus': validationStatus},
          <String, dynamic>{'tenantId': tenantId});

  /// ⭐ 2026-12-14 (parité web staff/[id] L365-385) — demande de document :
  /// un email avec lien de téléversement est envoyé au collaborateur par le
  /// backend (le staffId est résolu en candidateId côté serveur). Réponse :
  /// {uploadUrl, message}.
  Future<Map<String, dynamic>?> requestDocumentUpload(
          String tenantId, String staffId) =>
      _write('POST', '/hr/recruitment/document-upload/send',
          <String, dynamic>{'staffId': staffId},
          <String, dynamic>{'tenantId': tenantId});

  /// POST /hr/contracts — étape 4 (création du contrat du brouillon).
  Future<Map<String, dynamic>?> createContract(Map<String, dynamic> payload) =>
      _write('POST', '/hr/contracts', payload);

  /// GET /hr/contracts/:id — comparaison du brouillon après retour arrière.
  Future<Map<String, dynamic>?> getContract(String tenantId, String contractId) =>
      _get('/hr/contracts/$contractId', query: <String, dynamic>{'tenantId': tenantId});

  /// DELETE /hr/contracts/:id — suppression du brouillon DRAFT non signé.
  Future<Map<String, dynamic>?> deleteContract(String contractId) =>
      _write('DELETE', '/hr/contracts/$contractId');

  /// POST /hr/contracts/:id/sign-manual — signature manuscrite déclarée
  /// (mention MANUSCRITE_PAPIER : contrat → ACTIVE, staff → ACTIVE).
  Future<Map<String, dynamic>?> signManual(
    String tenantId,
    String contractId, {
    String? signerName,
    String? employeeName,
  }) =>
      _write('POST', '/hr/contracts/$contractId/sign-manual', <String, dynamic>{
        'signerName': signerName,
        'employeeName': employeeName,
      }, <String, dynamic>{'tenantId': tenantId});

  /// POST /hr/contracts/onboarding/complete — finalisation de l'embauche
  /// ({ sendEmail, asyncSign } — asyncSign: true = signature à distance).
  Future<Map<String, dynamic>?> completeOnboarding(
    String tenantId,
    String staffId,
    String contractId, {
    required bool sendEmail,
    bool asyncSign = false,
  }) =>
      _write('POST', '/hr/contracts/onboarding/complete', <String, dynamic>{
        'staffId': staffId,
        'contractId': contractId,
        'sendEmail': sendEmail,
        'asyncSign': asyncSign,
      }, <String, dynamic>{'tenantId': tenantId});

  /// POST /hr/contracts/onboarding/abort — abandon : purge INTÉGRALE du
  /// brouillon (fiche, contrats, documents, indemnités, candidature).
  Future<Map<String, dynamic>?> abortOnboarding(String tenantId, String staffId) =>
      _write('POST', '/hr/contracts/onboarding/abort',
          <String, dynamic>{'staffId': staffId},
          <String, dynamic>{'tenantId': tenantId});

  // ── PDF du contrat ──

  /// Génère puis télécharge le PDF du contrat : POST /hr/contracts/:id/generate-pdf
  /// renvoie { pdfUrl } (PDF hébergé) ; repli sur GET /hr/contracts/:id/pdf
  /// (octets, régénère si absent) — même mécanisme que terminationDocumentBytes.
  Future<Uint8List?> contractPdfBytes(String tenantId, String contractId) async {
    try {
      final Map<String, dynamic>? res = await _write(
        'POST',
        '/hr/contracts/$contractId/generate-pdf',
        null,
        <String, dynamic>{'tenantId': tenantId},
      );
      final String? pdfUrl = s(res?['pdfUrl']);
      if (pdfUrl != null && pdfUrl.isNotEmpty) {
        final Uint8List? hosted = await _downloadBytes(pdfUrl);
        if (hosted != null) return hosted;
      }
    } on ApiException {
      // Échec de génération → repli sur le téléchargement direct (GET /pdf).
    }
    return _downloadBytes('/hr/contracts/$contractId/pdf',
        query: <String, dynamic>{'tenantId': tenantId});
  }

  Future<Uint8List?> _downloadBytes(String url,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final String target = url.startsWith('http')
          ? url
          : (url.startsWith('/api') ? url : '/api$url');
      final Response<List<int>> res = await _dio.get<List<int>>(
        target,
        queryParameters: query,
        options: Options(responseType: ResponseType.bytes),
      );
      return res.data == null ? null : Uint8List.fromList(res.data!);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  // ── Helpers privés (copie des conventions hr_repository.dart) ──

  Future<Map<String, dynamic>?> _write(
    String method,
    String path, [
    Object? body,
    Map<String, dynamic> query = const <String, dynamic>{},
  ]) async {
    try {
      final Response<dynamic> res = await _dio.request<dynamic>(
        path,
        data: body,
        queryParameters: _clean(query),
        options: Options(method: method),
      );
      return res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : null;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<Map<String, dynamic>?> _get(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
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
