import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository dédié RECRUTEMENT — parité web RecruitmentWorkspace.tsx +
// TestQuestionnaireManager.tsx. Appelle les MÊMES endpoints NestJS que le web
// (`hr/recruitment/jobs|candidates|applications|interviews|tests|test-results|
//  talent-pool|questionnaires|test-responses`, `hr/contracts`,
// `departments`, `settings/identity`).
// Échec silencieux en LECTURE (liste vide / null — comme le web), erreur
// explicite (ApiException — message FR prêt à afficher) en ÉCRITURE.
// ═══════════════════════════════════════════════════════════════════════════

/// Offre d'emploi détaillée (GET /hr/recruitment/jobs — miroir interface Job
/// du RecruitmentWorkspace web, L64-85).
class HrJobOffer {
  final String id;
  final String? ref;
  final String? title;
  final String? dept;
  final String? loc;
  final String? salary;
  final String? contractType;
  final String? statutContractuel;
  final String? academicLevel;
  final String? experience;
  final String? skillsRequired;
  final String? assets;
  final String? description;
  final String? missions;
  final String? responsibilities;
  final String status;
  final String? slug;
  final String? publishedAt;
  final String? createdAt;
  final int candidatesCount;

  const HrJobOffer({
    required this.id,
    this.ref,
    this.title,
    this.dept,
    this.loc,
    this.salary,
    this.contractType,
    this.statutContractuel,
    this.academicLevel,
    this.experience,
    this.skillsRequired,
    this.assets,
    this.description,
    this.missions,
    this.responsibilities,
    required this.status,
    this.slug,
    this.publishedAt,
    this.createdAt,
    this.candidatesCount = 0,
  });

  factory HrJobOffer.fromJson(Map<String, dynamic> json) {
    final dynamic count = json['_count'];
    return HrJobOffer(
      id: _s(json['id']) ?? '',
      ref: _s(json['ref']),
      title: _s(json['title']),
      dept: _s(json['dept'] ?? json['department']),
      loc: _s(json['loc'] ?? json['location']),
      salary: _s(json['salary']),
      contractType: _s(json['contractType']),
      statutContractuel: _s(json['statutContractuel']),
      academicLevel: _s(json['academicLevel'] ?? json['requiredEducation']),
      experience: _s(json['experience'] ?? json['requiredExperience']),
      skillsRequired: _s(json['skillsRequired']),
      assets: _s(json['assets']),
      description: _s(json['description']),
      missions: _s(json['missions'] ?? json['keyMissions']),
      responsibilities: _s(json['responsibilities']),
      status: _s(json['status']) ?? 'BROUILLON',
      slug: _s(json['slug']),
      publishedAt: _s(json['publishedAt']),
      createdAt: _s(json['createdAt']),
      candidatesCount: count is Map<String, dynamic> ? _i(count['applications']) : 0,
    );
  }
}

/// Document d'un candidat (c.documents[] — CV, lettres, diplôme…).
class HrCandidateDoc {
  final String id;
  final String? documentType;
  final String? fileName;
  final String? filePath;
  final int? fileSize;
  final String? mimeType;
  final String? category;
  final String? createdAt;

  const HrCandidateDoc({
    required this.id,
    this.documentType,
    this.fileName,
    this.filePath,
    this.fileSize,
    this.mimeType,
    this.category,
    this.createdAt,
  });

  factory HrCandidateDoc.fromJson(Map<String, dynamic> json) => HrCandidateDoc(
        id: _s(json['id']) ?? '',
        documentType: _s(json['documentType']),
        fileName: _s(json['fileName']),
        filePath: _s(json['filePath']),
        fileSize: json['fileSize'] == null ? null : _i(json['fileSize']),
        mimeType: _s(json['mimeType']),
        category: _s(json['category']),
        createdAt: _s(json['createdAt']),
      );
}

/// Candidature d'un candidat (c.applications[] — multi-postulation, miroir
/// web L529-541). Porte aussi le contrat DRAFT/PENDING/AUTO rattaché au
/// staff (app.staff.contracts[0]) pour l'onglet Embauches.
class HrCandidateApp {
  final String id;
  final String? jobId;
  final String? jobTitle;
  final String status;
  final num score;
  final num scoreCV;
  final num scoreLetter;
  final num scoreMatching;
  final String? staffId;
  final String? createdAt;
  final String? matchDetail;
  final String? risks;
  final String? riskDetail;
  final String? review;
  final String? contractId;
  final String? contractStatus;
  final bool isEmployerSigned;
  final bool isEmployeeSigned;
  final String? contractStartDate;
  final String? contractType;

  const HrCandidateApp({
    required this.id,
    this.jobId,
    this.jobTitle,
    required this.status,
    this.score = 0,
    this.scoreCV = 0,
    this.scoreLetter = 0,
    this.scoreMatching = 0,
    this.staffId,
    this.createdAt,
    this.matchDetail,
    this.risks,
    this.riskDetail,
    this.review,
    this.contractId,
    this.contractStatus,
    this.isEmployerSigned = false,
    this.isEmployeeSigned = false,
    this.contractStartDate,
    this.contractType,
  });

  factory HrCandidateApp.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> job =
        json['job'] is Map<String, dynamic> ? json['job'] as Map<String, dynamic> : const <String, dynamic>{};
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const <String, dynamic>{};
    final List<Map<String, dynamic>> contracts = _asMapList(staff['contracts']);
    final Map<String, dynamic> contract =
        contracts.isNotEmpty ? contracts.first : const <String, dynamic>{};
    final Map<String, dynamic> terms =
        contract['terms'] is Map<String, dynamic> ? contract['terms'] as Map<String, dynamic> : const <String, dynamic>{};
    return HrCandidateApp(
      id: _s(json['id']) ?? '',
      jobId: _s(json['jobId']),
      jobTitle: _s(job['title']),
      status: _s(json['status']) ?? 'NOUVEAU',
      score: _n(json['score']),
      scoreCV: _n(json['scoreCV']),
      scoreLetter: _n(json['scoreLetter']),
      scoreMatching: _n(json['scoreMatching']),
      staffId: _s(json['staffId'] ?? staff['id']),
      createdAt: _s(json['createdAt']),
      matchDetail: _s(json['matchDetail']),
      risks: _s(json['risks']),
      riskDetail: _s(json['riskDetail']),
      review: _s(json['review']),
      contractId: _s(contract['id']),
      contractStatus: _s(contract['status']),
      isEmployerSigned: terms['employerSignedAt'] != null,
      isEmployeeSigned: contract['signedAt'] != null,
      contractStartDate: _s(contract['startDate']),
      contractType: _s(contract['contractType']),
    );
  }
}

/// Candidat complet (GET /hr/recruitment/candidates — payload enrichi du
/// service : _finalScore, _avgInterviewScore, _avgTestScore, _scoreBreakdown,
/// applications → job/staff.contracts, documents, academicProfile, history).
class HrCandidateProfile {
  final String id;
  final String? firstName;
  final String? lastName;
  final String? email;
  final String? phone;
  final String? address;
  final String? gender;
  final String? createdAt;
  final int finalScore;
  final int? interviewScore;
  final int? testScore;
  final String? scoreBreakdown;
  final String? applicationId;
  final String? jobTitle;
  final String status;
  final String? risks;
  final String? riskDetail;
  final String? matchDetail;
  final String? review;
  final Map<String, dynamic>? academicProfile;
  final List<HrCandidateDoc> documents;
  final List<HrCandidateApp> applications;
  final List<Map<String, dynamic>> history;

  const HrCandidateProfile({
    required this.id,
    this.firstName,
    this.lastName,
    this.email,
    this.phone,
    this.address,
    this.gender,
    this.createdAt,
    this.finalScore = 0,
    this.interviewScore,
    this.testScore,
    this.scoreBreakdown,
    this.applicationId,
    this.jobTitle,
    this.status = 'NOUVEAU',
    this.risks,
    this.riskDetail,
    this.matchDetail,
    this.review,
    this.academicProfile,
    this.documents = const <HrCandidateDoc>[],
    this.applications = const <HrCandidateApp>[],
    this.history = const <Map<String, dynamic>>[],
  });

  String get fullName => '$firstName $lastName'.trim();

  /// Candidature principale = première de la liste (même règle que le web).
  HrCandidateApp? get primaryApp =>
      applications.isNotEmpty ? applications.first : null;

  factory HrCandidateProfile.fromJson(Map<String, dynamic> json) {
    final List<Map<String, dynamic>> apps = _asMapList(json['applications']);
    final Map<String, dynamic> primary =
        apps.isNotEmpty ? apps.first : const <String, dynamic>{};
    final Map<String, dynamic> job =
        primary['job'] is Map<String, dynamic> ? primary['job'] as Map<String, dynamic> : const <String, dynamic>{};
    return HrCandidateProfile(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']),
      lastName: _s(json['lastName']),
      email: _s(json['email']),
      phone: _s(json['phone']),
      address: _s(json['address']),
      gender: _s(json['gender']),
      createdAt: _s(json['createdAt']),
      finalScore: _i(json['_finalScore']),
      interviewScore: json['_avgInterviewScore'] == null ? null : _i(json['_avgInterviewScore']),
      testScore: json['_avgTestScore'] == null ? null : _i(json['_avgTestScore']),
      scoreBreakdown: _s(json['_scoreBreakdown']),
      applicationId: _s(primary['id']),
      jobTitle: _s(job['title']),
      status: _s(primary['status']) ?? 'NOUVEAU',
      risks: _s(primary['risks']),
      riskDetail: _s(primary['riskDetail']),
      matchDetail: _s(primary['matchDetail']),
      review: _s(primary['review']),
      academicProfile: json['academicProfile'] is Map<String, dynamic>
          ? json['academicProfile'] as Map<String, dynamic>
          : null,
      documents: _asMapList(json['documents']).map(HrCandidateDoc.fromJson).toList(),
      applications: apps.map(HrCandidateApp.fromJson).toList(),
      history: _asMapList(primary['history']),
    );
  }
}

/// Entretien (GET /hr/recruitment/interviews — miroir interface Interview web).
class HrInterview {
  final String id;
  final String? candidateId;
  final String? candidateName;
  final String? type;
  final String? date;
  final String? time;
  final String? format;
  final String? evaluator;
  final num score;
  final String? comments;
  final String status;
  final String? result;
  final String? feedback;
  final String? meetingLink;
  final String? phoneNumber;

  const HrInterview({
    required this.id,
    this.candidateId,
    this.candidateName,
    this.type,
    this.date,
    this.time,
    this.format,
    this.evaluator,
    this.score = 0,
    this.comments,
    this.status = 'PLANIFIÉ',
    this.result,
    this.feedback,
    this.meetingLink,
    this.phoneNumber,
  });

  factory HrInterview.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> candidate =
        json['candidate'] is Map<String, dynamic> ? json['candidate'] as Map<String, dynamic> : const <String, dynamic>{};
    return HrInterview(
      id: _s(json['id']) ?? '',
      candidateId: _s(json['candidateId'] ?? candidate['id']),
      candidateName: _s('${candidate['firstName'] ?? ''} ${candidate['lastName'] ?? ''}'.trim()),
      type: _s(json['type']),
      date: _s(json['date']),
      time: _s(json['time']),
      format: _s(json['format']),
      evaluator: _s(json['evaluator']),
      score: _n(json['score']),
      comments: _s(json['comments']),
      status: _s(json['status']) ?? 'PLANIFIÉ',
      result: _s(json['result']),
      feedback: _s(json['feedback']),
      meetingLink: _s(json['meetingLink']),
      phoneNumber: _s(json['phoneNumber']),
    );
  }
}

/// Entrée de la base de talents (GET /hr/recruitment/talent-pool).
class HrTalentPoolEntry {
  final String id;
  final String? candidateId;
  final String? name;
  final String? email;
  final String? phone;
  final String? category;
  final String? status;
  final String? createdAt;

  const HrTalentPoolEntry({
    required this.id,
    this.candidateId,
    this.name,
    this.email,
    this.phone,
    this.category,
    this.status,
    this.createdAt,
  });

  factory HrTalentPoolEntry.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> candidate =
        json['candidate'] is Map<String, dynamic> ? json['candidate'] as Map<String, dynamic> : const <String, dynamic>{};
    return HrTalentPoolEntry(
      id: _s(json['id']) ?? '',
      candidateId: _s(json['candidateId'] ?? candidate['id']),
      name: _s('${candidate['firstName'] ?? ''} ${candidate['lastName'] ?? ''}'.trim()),
      email: _s(candidate['email']),
      phone: _s(candidate['phone']),
      category: _s(json['category']),
      status: _s(json['status']),
      createdAt: _s(json['createdAt']),
    );
  }
}

/// Questionnaire de test (GET /hr/recruitment/questionnaires — miroir
/// interface Questionnaire du TestQuestionnaireManager web).
class HrQuestionnaire {
  final String id;
  final String? title;
  final String? description;
  final String? testType;
  final int durationMinutes;
  final int passingScore;
  final int maxScore;
  final String status;
  final String? instructions;
  final String? createdAt;
  final List<Map<String, dynamic>> questions;

  const HrQuestionnaire({
    required this.id,
    this.title,
    this.description,
    this.testType,
    this.durationMinutes = 30,
    this.passingScore = 60,
    this.maxScore = 100,
    this.status = 'DRAFT',
    this.instructions,
    this.createdAt,
    this.questions = const <Map<String, dynamic>>[],
  });

  factory HrQuestionnaire.fromJson(Map<String, dynamic> json) => HrQuestionnaire(
        id: _s(json['id']) ?? '',
        title: _s(json['title']),
        description: _s(json['description']),
        testType: _s(json['testType']),
        durationMinutes: _i(json['durationMinutes'] ?? 30),
        passingScore: _i(json['passingScore'] ?? 60),
        maxScore: _i(json['maxScore'] ?? 100),
        status: _s(json['status']) ?? 'DRAFT',
        instructions: _s(json['instructions']),
        createdAt: _s(json['createdAt']),
        questions: _asMapList(json['questions']),
      );
}

/// Réponse d'un candidat à un questionnaire (GET
/// /hr/recruitment/questionnaires/:id/responses — miroir TestResponse web).
class HrQuestionnaireResponse {
  final String id;
  final String? candidateName;
  final String? candidateEmail;
  final String status;
  final String? startedAt;
  final String? submittedAt;
  final num? autoScore;
  final num? autoScoreMax;
  final num? autoScorePercent;
  final num? recruiterScore;
  final String? recruiterFeedback;

  const HrQuestionnaireResponse({
    required this.id,
    this.candidateName,
    this.candidateEmail,
    this.status = 'PENDING',
    this.startedAt,
    this.submittedAt,
    this.autoScore,
    this.autoScoreMax,
    this.autoScorePercent,
    this.recruiterScore,
    this.recruiterFeedback,
  });

  factory HrQuestionnaireResponse.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> candidate =
        json['candidate'] is Map<String, dynamic> ? json['candidate'] as Map<String, dynamic> : const <String, dynamic>{};
    return HrQuestionnaireResponse(
      id: _s(json['id']) ?? '',
      candidateName: _s(json['candidateName'] ??
          '${candidate['firstName'] ?? ''} ${candidate['lastName'] ?? ''}'.trim()),
      candidateEmail: _s(json['candidateEmail'] ?? candidate['email']),
      status: _s(json['status']) ?? 'PENDING',
      startedAt: _s(json['startedAt']),
      submittedAt: _s(json['submittedAt']),
      autoScore: json['autoScore'] == null ? null : _n(json['autoScore']),
      autoScoreMax: json['autoScoreMax'] == null ? null : _n(json['autoScoreMax']),
      autoScorePercent: json['autoScorePercent'] == null ? null : _n(json['autoScorePercent']),
      recruiterScore: json['recruiterScore'] == null ? null : _n(json['recruiterScore']),
      recruiterFeedback: _s(json['recruiterFeedback']),
    );
  }
}

// ─── Helpers partagés (même style que hr_repository.dart) ───────────────────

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
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class HrRecruitmentRepository {
  HrRecruitmentRepository(this._dio);

  final Dio _dio;

  // ════════════════════════════════════════════════════════════════════════
  // LECTURES — échec silencieux (liste vide / null), comme le web.
  // ════════════════════════════════════════════════════════════════════════

  /// GET /hr/recruitment/jobs — offres détaillées (recruitment.controller L48).
  Future<List<HrJobOffer>> jobs(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/recruitment/jobs', query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrJobOffer.fromJson).toList();
  }

  /// GET /hr/recruitment/candidates — profils complets (recruitment.controller
  /// L100 ; payload enrichi côté service L379-476).
  Future<List<HrCandidateProfile>> candidates(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/recruitment/candidates',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrCandidateProfile.fromJson).toList();
  }

  /// GET /hr/recruitment/interviews (recruitment.controller L160).
  Future<List<HrInterview>> interviews(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/recruitment/interviews',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrInterview.fromJson).toList();
  }

  /// GET /hr/recruitment/talent-pool (recruitment.controller L255).
  Future<List<HrTalentPoolEntry>> talentPool(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/recruitment/talent-pool',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrTalentPoolEntry.fromJson).toList();
  }

  /// GET /hr/recruitment/questionnaires (test-questionnaire.controller L55).
  Future<List<HrQuestionnaire>> questionnaires(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/recruitment/questionnaires',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrQuestionnaire.fromJson).toList();
  }

  /// GET /hr/recruitment/questionnaires/:id/responses
  /// (test-questionnaire.controller L128).
  Future<List<HrQuestionnaireResponse>> questionnaireResponses(
    String tenantId,
    String questionnaireId,
  ) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/recruitment/questionnaires/$questionnaireId/responses',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrQuestionnaireResponse.fromJson).toList();
  }

  /// GET /hr/recruitment/test-responses/:id — détail des réponses d'un
  /// candidat (test-questionnaire.controller L139).
  Future<Map<String, dynamic>?> testResponseDetail(
    String tenantId,
    String responseId,
  ) =>
      _get('/hr/recruitment/test-responses/$responseId',
          query: <String, dynamic>{'tenantId': tenantId});

  /// GET /departments — catalogue pour le sélecteur du formulaire d'offre
  /// (departments.controller L32 ; tenant résolu via l'en-tête X-Tenant-ID).
  Future<List<String>> departmentNames() async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _getRaw('/departments'));
    return rows
        .map((Map<String, dynamic> d) => _s(d['name']) ?? '')
        .where((String n) => n.isNotEmpty)
        .toList();
  }

  /// GET /settings/identity — identité de l'établissement (adresse auto-remplie
  /// du formulaire d'offre, miroir web L601-620 ; settings.controller L636).
  Future<Map<String, dynamic>?> tenantIdentity() => _get('/settings/identity');

  /// GET /hr/recruitment/recruiter-profile — pré-remplissage du formulaire
  /// d'entretien (format/évaluateur/délai — recruitment.controller L356).
  Future<Map<String, dynamic>?> recruiterProfile(String tenantId) =>
      _get('/hr/recruitment/recruiter-profile',
          query: <String, dynamic>{'tenantId': tenantId});

  // ════════════════════════════════════════════════════════════════════════
  // ÉCRITURES — mêmes routes que le web. Chaque méthode lève une
  // [ApiException] avec message FR affichable.
  // ════════════════════════════════════════════════════════════════════════

  // ── Offres d'emploi (recruitment.controller L65-96) ──
  Future<Map<String, dynamic>?> createJob(Map<String, dynamic> payload) =>
      _write('POST', '/hr/recruitment/jobs', payload);

  Future<Map<String, dynamic>?> updateJob(
          String id, Map<String, dynamic> payload) =>
      _write('PUT', '/hr/recruitment/jobs/$id', payload);

  Future<Map<String, dynamic>?> deactivateJob(String id) =>
      _write('PUT', '/hr/recruitment/jobs/$id/deactivate');

  Future<Map<String, dynamic>?> republishJob(String id) =>
      _write('PUT', '/hr/recruitment/jobs/$id/republish');

  Future<Map<String, dynamic>?> deleteJob(String id) =>
      _write('DELETE', '/hr/recruitment/jobs/$id');

  // ── Candidats & candidatures (recruitment.controller L105-156, L385) ──
  Future<Map<String, dynamic>?> createCandidate(Map<String, dynamic> payload) =>
      _write('POST', '/hr/recruitment/candidates', payload);

  Future<Map<String, dynamic>?> deleteCandidate(String id) =>
      _write('DELETE', '/hr/recruitment/candidates/$id');

  Future<Map<String, dynamic>?> createApplication(Map<String, dynamic> payload) =>
      _write('POST', '/hr/recruitment/applications', payload);

  /// PUT applications/:id/status — { status, review? } (UpdateApplicationStatusDto).
  Future<Map<String, dynamic>?> updateApplicationStatus(
    String id, {
    required String status,
    String? review,
  }) =>
      _write('PUT', '/hr/recruitment/applications/$id/status',
          <String, dynamic>{'status': status, 'review': review});

  /// POST applications/:id/reassign — { newJobId, reason? } (ReassignApplicationDto,
  /// recruitment.controller L385) — réaffectation multi-postes d'un staff embauché.
  Future<Map<String, dynamic>?> reassignApplication(
    String id, {
    required String newJobId,
    String? reason,
  }) =>
      _write('POST', '/hr/recruitment/applications/$id/reassign',
          <String, dynamic>{'newJobId': newJobId, 'reason': reason});

  // ── Entretiens (recruitment.controller L165-194) ──
  Future<Map<String, dynamic>?> createInterview(Map<String, dynamic> payload) =>
      _write('POST', '/hr/recruitment/interviews', payload);

  Future<Map<String, dynamic>?> updateInterview(
          String id, Map<String, dynamic> payload) =>
      _write('PUT', '/hr/recruitment/interviews/$id', payload);

  /// PUT interviews/:id/validate — { status: 'TERMINÉ', result, score, feedback }
  /// (ValidateInterviewDto — recruitment.controller L183).
  Future<Map<String, dynamic>?> validateInterview(
    String id, {
    required String result,
    required num score,
    String? feedback,
  }) =>
      _write('PUT', '/hr/recruitment/interviews/$id/validate',
          <String, dynamic>{
            'status': 'TERMINÉ',
            'result': result,
            'score': score.toInt(),
            'feedback': feedback,
          });

  Future<Map<String, dynamic>?> deleteInterview(String id) =>
      _write('DELETE', '/hr/recruitment/interviews/$id');

  // ── Base de talents (recruitment.controller L255-268) ──
  Future<Map<String, dynamic>?> addToTalentPool(
    String candidateId, {
    required String category,
    required String status,
  }) =>
      _write('POST', '/hr/recruitment/talent-pool/$candidateId',
          <String, dynamic>{'category': category, 'status': status});

  Future<Map<String, dynamic>?> removeFromTalentPool(String id) =>
      _write('DELETE', '/hr/recruitment/talent-pool/$id');

  // ── Questionnaires (test-questionnaire.controller L43-160) ──
  Future<Map<String, dynamic>?> saveQuestionnaire(
    Map<String, dynamic> payload, {
    String? id,
  }) =>
      id == null
          ? _write('POST', '/hr/recruitment/questionnaires', payload)
          : _write('PUT', '/hr/recruitment/questionnaires/$id', payload);

  Future<Map<String, dynamic>?> publishQuestionnaire(String id) =>
      _write('PUT', '/hr/recruitment/questionnaires/$id/publish');

  Future<Map<String, dynamic>?> deleteQuestionnaire(String id) =>
      _write('DELETE', '/hr/recruitment/questionnaires/$id');

  /// POST questionnaires/:id/send — { candidateId } ; renvoie { testUrl }.
  Future<Map<String, dynamic>?> sendQuestionnaire(
    String id,
    String candidateId,
  ) =>
      _write('POST', '/hr/recruitment/questionnaires/$id/send',
          <String, dynamic>{'candidateId': candidateId});

  /// PUT test-responses/:id/score — { recruiterScore, recruiterFeedback }
  /// (test-questionnaire.controller L150).
  Future<Map<String, dynamic>?> scoreTestResponse(
    String id, {
    required num recruiterScore,
    String? recruiterFeedback,
  }) =>
      _write('PUT', '/hr/recruitment/test-responses/$id/score',
          <String, dynamic>{
            'recruiterScore': recruiterScore.toInt(),
            'recruiterFeedback': recruiterFeedback,
          });

  // ── Contrats & signatures (contracts-prisma.controller) ──
  /// POST /hr/contracts — création d'un contrat brouillon pour un staff
  /// éligible sans contrat (contracts-prisma.controller L41, CreateContractDto).
  Future<Map<String, dynamic>?> createContract(Map<String, dynamic> payload) =>
      _write('POST', '/hr/contracts', payload);

  /// POST /hr/contracts/:id/resend-sign-email — relance du lien de signature
  /// candidat (contracts-prisma.controller L586).
  Future<Map<String, dynamic>?> resendContractSignEmail(String contractId) =>
      _write('POST', '/hr/contracts/$contractId/resend-sign-email');

  /// Téléchargement des octets d'un document candidat via l'endpoint
  /// authentifié (recruitment.controller L327 — réponses binaires).
  Future<Uint8List?> documentBytes(String candidateId, String docId) async {
    try {
      final Response<List<int>> res = await _dio.get<List<int>>(
        '/hr/recruitment/candidates/$candidateId/documents/$docId/download',
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 180),
        ),
      );
      final List<int>? data = res.data;
      if (data == null || data.isEmpty) return null;
      return Uint8List.fromList(data);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// Téléchargement d'un fichier hébergé à une URL absolue (documents dont
  /// `filePath` est déjà une URL https — miroir du comportement web L2168).
  Future<Uint8List?> externalBytes(String url) async {
    try {
      final Response<List<int>> res = await _dio.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 180),
        ),
      );
      final List<int>? data = res.data;
      if (data == null || data.isEmpty) return null;
      return Uint8List.fromList(data);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  // ── Helpers privés (identiques à hr_repository.dart) ──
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
