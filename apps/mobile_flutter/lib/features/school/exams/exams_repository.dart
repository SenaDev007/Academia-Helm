import 'dart:typed_data';

import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du module Examens, Notes & Bulletins — appelle les MÊMES
// endpoints NestJS que le web (`institutional-exams/*`, `exams/promotion`,
// `federis/school/national-exams`, `all-classes`, `pedagogy/class-subjects`,
// `settings/academic-years/:id/periods`).
// Échec silencieux par appel (section vide), comme le web.
// ═══════════════════════════════════════════════════════════════════════════

/// Évaluation — miroir de l'interface `Evaluation` du web
/// (`/app/exams/evaluations/page.tsx`).
class ExamEvaluation {
  final String id;
  final String? title;
  final String evaluationDate;
  final num maxScore;
  final num coefficient;
  final String status;
  final String? classId;
  final String? className;
  final String? subjectId;
  final String? subjectName;
  /// ⭐ 2026-12-29 — Santé & Sport : code/abréviation de la matière (objet
  /// `subject` imbriqué) — détection EPS (isEpsSubject, eps_subject.dart).
  final String? subjectCode;
  final String? subjectAbbreviation;
  final String? evaluationTypeId;
  final String? evaluationTypeName;
  final String? evaluationTypeCode;
  final String? periodId;
  final String? periodName;
  final int gradesCount;
  /// Dates de session (miroir web : startDate/endDate du regroupement).
  final String? startDate;
  final String? endDate;
  /// Langue de la matière (filtrage piste linguistique — miroir web
  /// matchesLevelLanguage : null/FR toujours inclus côté piste FR).
  final String? subjectLanguage;
  /// ⭐ 2026-12-16 (PARITÉ WEB — registre/page.tsx:539-546) : coefficient de la
  ///    MATIÈRE embarqué dans l'évaluation (`subject.coefficient`) — source
  ///    UNIQUE du registre secondaire + de l'éditeur de coefficient (le web
  ///    lit TOUJOURS `ev.subject.coefficient`, jamais la table class_subjects).
  final num? subjectCoefficient;

  const ExamEvaluation({
    required this.id,
    this.title,
    required this.evaluationDate,
    required this.maxScore,
    required this.coefficient,
    required this.status,
    this.classId,
    this.className,
    this.subjectId,
    this.subjectName,
    this.subjectCode,
    this.subjectAbbreviation,
    this.evaluationTypeId,
    this.evaluationTypeName,
    this.evaluationTypeCode,
    this.periodId,
    this.periodName,
    this.gradesCount = 0,
    this.startDate,
    this.endDate,
    this.subjectLanguage,
    this.subjectCoefficient,
  });

  factory ExamEvaluation.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> subject =
        json['subject'] is Map<String, dynamic> ? json['subject'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> etype = json['evaluationType'] is Map<String, dynamic>
        ? json['evaluationType'] as Map<String, dynamic>
        : const {};
    final Map<String, dynamic> period =
        json['period'] is Map<String, dynamic> ? json['period'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> counts =
        json['_count'] is Map<String, dynamic> ? json['_count'] as Map<String, dynamic> : const {};
    return ExamEvaluation(
      id: _s(json['id']) ?? '',
      title: _s(json['title']),
      evaluationDate: _s(json['evaluationDate']) ?? '',
      maxScore: _n(json['maxScore']),
      coefficient: _n(json['coefficient']),
      status: _s(json['status']) ?? 'DRAFT',
      classId: _s(cls['id'] ?? json['classId']),
      className: _s(cls['name'] ?? json['className']),
      subjectId: _s(subject['id'] ?? json['subjectId']),
      subjectName: _s(subject['name'] ?? json['subjectName']),
      subjectCode: _s(subject['code'] ?? json['subjectCode']),
      subjectAbbreviation: _s(subject['abbreviation'] ?? json['subjectAbbreviation']),
      evaluationTypeId: _s(etype['id'] ?? json['evaluationTypeId']),
      evaluationTypeName: _s(etype['name'] ?? json['evaluationTypeName']),
      evaluationTypeCode: _s(etype['code'] ?? json['evaluationTypeCode']),
      periodId: _s(period['id'] ?? json['periodId']),
      periodName: _s(period['name'] ?? json['periodName']),
      gradesCount: (counts['grades'] is num) ? (counts['grades'] as num).toInt() : 0,
      startDate: _s(json['startDate']),
      endDate: _s(json['endDate']),
      subjectLanguage: _s(subject['language']),
      subjectCoefficient:
          subject['coefficient'] is num ? subject['coefficient'] as num : null,
    );
  }

  /// Libellé affiché — titre, sinon « Type — Matière » (comme le web).
  String get displayTitle {
    if (title != null && title!.trim().isNotEmpty) return title!;
    final String t = evaluationTypeName ?? '';
    final String s = subjectName ?? '';
    if (t.isNotEmpty && s.isNotEmpty) return '$t — $s';
    return t.isEmpty ? 'Évaluation' : t;
  }
}

/// Type d'évaluation configurable (EM1, EM2, EC, EP, First CA…).
class ExamEvaluationType {
  final String id;
  final String name;
  final String? code;
  final num defaultMaxScore;
  final num defaultCoefficient;

  const ExamEvaluationType({
    required this.id,
    required this.name,
    this.code,
    required this.defaultMaxScore,
    required this.defaultCoefficient,
  });

  factory ExamEvaluationType.fromJson(Map<String, dynamic> json) {
    return ExamEvaluationType(
      id: _s(json['id']) ?? '',
      name: _s(json['name']) ?? _s(json['code']) ?? 'Type',
      code: _s(json['code']),
      defaultMaxScore: _n(json['defaultMaxScore'] ?? json['maxScore']),
      defaultCoefficient: _n(json['defaultCoefficient'] ?? json['coefficient']),
    );
  }
}

/// Période (Trimestre 1/2/3 — premier trimestre…).
/// ⭐ Cartes Trimestres du web (PeriodCardGrid) : dates + badges
/// « En cours » / « Clôturé » + tri par periodOrder.
class ExamPeriod {
  final String id;
  final String name;
  final String? startDate;
  final String? endDate;
  final bool isActive;
  final bool isClosed;
  final int periodOrder;

  const ExamPeriod({
    required this.id,
    required this.name,
    this.startDate,
    this.endDate,
    this.isActive = false,
    this.isClosed = false,
    this.periodOrder = 999,
  });

  factory ExamPeriod.fromJson(Map<String, dynamic> json) => ExamPeriod(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['label']) ?? 'Période',
        startDate: _s(json['startDate'] ?? json['start']),
        endDate: _s(json['endDate'] ?? json['end']),
        isActive: json['isActive'] == true || json['isCurrent'] == true,
        isClosed: json['isClosed'] == true || json['closed'] == true,
        periodOrder: ((json['periodOrder'] ?? json['order'] ?? 999) as num?)?.toInt() ?? 999,
      );
}

/// Matière affectée à une classe (`class_subjects` du module Pédagogie).
class ClassSubject {
  final String classId;
  final String subjectId;
  final String subjectName;
  final num coefficient;

  /// Langue de la matière ('FR'/'EN'/'null') — filtre piste linguistique
  /// (miroir matchesLevelLanguage web).
  final String? language;

  const ClassSubject({
    required this.classId,
    required this.subjectId,
    required this.subjectName,
    required this.coefficient,
    this.language,
  });

  factory ClassSubject.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> subject =
        json['subject'] is Map<String, dynamic> ? json['subject'] as Map<String, dynamic> : const {};
    return ClassSubject(
      classId: _s(json['academicClassId'] ?? json['classId']) ?? '',
      subjectId: _s(subject['id'] ?? json['subjectId']) ?? '',
      subjectName: _s(subject['name'] ?? json['subjectName'] ?? json['name']) ?? 'Matière',
      coefficient: _n(json['coefficient']),
      language: _s(subject['language'] ?? json['subjectLanguage'] ?? json['language']),
    );
  }
}

/// Note d'un élève pour une évaluation (grille de saisie).
class GradeRow {
  final String studentId;
  final String studentName;
  final String? matricule;
  final num? score;
  final bool isAbsent;
  /// ⭐ 2026-12-10 — Cas de maladie (miroir web) : null = présent ·
  /// 'ABSENT' = absent · 'SICK' = malade (marqué M — l'élève malade est
  /// absent pour raison de santé, donc isAbsent reste true).
  final String? absenceType;
  /// ⭐ Parité moyennes bulletins (maternelle) — code qualitatif TS/S/PS
  /// utilisé par l'agrégation « Bulletin trimestriel et annuel ».
  final String? qualitativeCode;
  /// ⭐ 2026-12-12 — CM /18 + CP /2 (PRIMAIRE piste FR, miroir web
  /// GradingSheet : la fiche normale du primaire a les mêmes colonnes CM/CP
  /// que le rattrapage). null = non renseigné.
  final num? cm;
  final num? cp;
  /// Genre de l'élève (payloads PDF vue par matière — rang « 1ᵉʳ/1ʳᵉ »).
  final String? gender;
  /// ⭐ 2026-12-29 — Santé & Sport : aptitude sportive de l'élève
  /// ('APTE'|'INAPTE'|null) — un élève INAPTE ne peut pas recevoir de note
  /// en EPS (cellule rouge non saisissable) et son EPS est exclue de ses
  /// moyennes (pattern isAbsent).
  final String? sportAptitude;

  const GradeRow({
    required this.studentId,
    required this.studentName,
    this.matricule,
    this.score,
    this.isAbsent = false,
    this.absenceType,
    this.qualitativeCode,
    this.cm,
    this.cp,
    this.gender,
    this.sportAptitude,
  });

  factory GradeRow.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic> ? json['student'] as Map<String, dynamic> : const {};
    final bool absent = json['isAbsent'] == true;
    return GradeRow(
      studentId: _s(student['id'] ?? json['studentId'] ?? json['id']) ?? '',
      studentName:
          _s(student['fullName'] ?? student['name'] ?? json['studentName'] ?? json['fullName']) ?? 'Élève',
      matricule: _s(student['matricule'] ?? json['matricule']),
      score: json['score'] == null ? null : _n(json['score']),
      isAbsent: absent,
      // ⭐ Cas de maladie : ABSENT/SICK (rétrocompatible — ancienne ligne
      // isAbsent=true sans absenceType → ABSENT).
      absenceType: _s(json['absenceType']) ?? (absent ? 'ABSENT' : null),
      qualitativeCode: _s(json['qualitativeCode']),
      cm: json['cm'] == null ? null : _n(json['cm']),
      cp: json['cp'] == null ? null : _n(json['cp']),
      gender: _s(student['gender'] ?? json['gender']),
      // ⭐ Santé & Sport : porté par la ligne (aplati) OU par l'objet student.
      sportAptitude: _s(json['sportAptitude'] ?? student['sportAptitude']),
    );
  }
}

/// ⭐ 2026-12-12 — RATTRAPAGE absence/maladie (nouvel onglet après
/// Déverrouillage) : élève éligible (marqué ABSENT/SICK en session normale)
/// + note de rattrapage éventuelle. Adaptation niveau : score (secondaire /
/// EN), cm+cp (primaire), qualitativeCode TS/S/PS (maternelle).
class RetakeRow {
  final String studentId;
  final String studentName;
  final String? matricule;
  /// Absence constatée en session NORMALE (motif d'éligibilité) — 'ABSENT'|'SICK'.
  final String absenceType;
  final num? score;
  final num? cm;
  final num? cp;
  final String? qualitativeCode;
  /// Encore absent/malade AU rattrapage lui-même (le Grade original reste
  /// alors en absence — trace conservée).
  final bool retakeAbsent;
  final String? retakeAbsenceType;
  /// null = aucune note de rattrapage enregistrée · 'DRAFT' · 'VALIDATED'.
  final String? status;
  /// ⭐ 2026-12-29 — Santé & Sport : aptitude sportive ('APTE'|'INAPTE'|null).
  /// Les élèves inaptes EPS sont déjà exclus côté serveur des fiches de
  /// rattrapage — champ conservé pour un traitement défensif identique.
  final String? sportAptitude;

  const RetakeRow({
    required this.studentId,
    required this.studentName,
    this.matricule,
    required this.absenceType,
    this.score,
    this.cm,
    this.cp,
    this.qualitativeCode,
    this.retakeAbsent = false,
    this.retakeAbsenceType,
    this.status,
    this.sportAptitude,
  });

  factory RetakeRow.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> retake =
        json['retake'] is Map<String, dynamic> ? json['retake'] as Map<String, dynamic> : const {};
    return RetakeRow(
      studentId: _s(json['studentId']) ?? '',
      studentName: _s(json['studentName']) ?? 'Élève',
      matricule: _s(json['matricule']),
      absenceType: _s(json['absenceType']) ?? 'ABSENT',
      score: retake['score'] == null ? null : _n(retake['score']),
      cm: retake['cm'] == null ? null : _n(retake['cm']),
      cp: retake['cp'] == null ? null : _n(retake['cp']),
      qualitativeCode: _s(retake['qualitativeCode']),
      retakeAbsent: retake['isAbsent'] == true,
      retakeAbsenceType: _s(retake['absenceType']),
      status: _s(retake['status']),
      // ⭐ Santé & Sport : ligne aplatie (ou objet student imbriqué).
      sportAptitude:
          _s(json['sportAptitude'] ?? (json['student'] is Map<String, dynamic> ? (json['student'] as Map<String, dynamic>)['sportAptitude'] : null)),
    );
  }
}

/// Fiche de rattrapage d'une évaluation (retour GET …/retakes/evaluations).
class RetakeSheetData {
  final String evaluationId;
  final num maxScore;
  final List<RetakeRow> rows;

  const RetakeSheetData({
    required this.evaluationId,
    required this.maxScore,
    required this.rows,
  });

  factory RetakeSheetData.fromJson(String evaluationId, Map<String, dynamic> json) {
    final List<Map<String, dynamic>> raw =
        json['rows'] is List ? (json['rows'] as List).whereType<Map<String, dynamic>>().toList() : const [];
    return RetakeSheetData(
      evaluationId: _s(json['evaluationId']) ?? evaluationId,
      maxScore: _n(json['maxScore'] ?? 20),
      rows: raw.map(RetakeRow.fromJson).toList(),
    );
  }

  bool get hasRetakes => rows.any((RetakeRow r) => r.status != null);
  bool get allValidated =>
      hasRetakes && rows.where((RetakeRow r) => r.status != null).every((RetakeRow r) => r.status == 'VALIDATED');
}

/// Workflow des bulletins d'une classe (miroir workflow-status backend).
class BulletinWorkflow {
  final String classId;
  final String className;
  final int draft;
  final int directorSigned;
  final int teacherDistributed;
  final int teacherSigned;
  final int teacherReturned;
  final int parentSent;
  final int blocked;
  final int total;

  const BulletinWorkflow({
    required this.classId,
    required this.className,
    required this.draft,
    required this.directorSigned,
    required this.teacherDistributed,
    required this.teacherSigned,
    required this.teacherReturned,
    required this.parentSent,
    required this.blocked,
    required this.total,
  });

  factory BulletinWorkflow.fromJson(
    Map<String, dynamic> json, {
    required String classId,
    required String className,
  }) {
    final Map<String, dynamic> summary =
        json['summary'] is Map<String, dynamic> ? json['summary'] as Map<String, dynamic> : const {};
    int c(String k) => (summary[k] is num) ? (summary[k] as num).toInt() : 0;
    return BulletinWorkflow(
      classId: classId,
      className: className,
      draft: c('DRAFT'),
      directorSigned: c('DIRECTOR_SIGNED'),
      teacherDistributed: c('TEACHER_DISTRIBUTED'),
      teacherSigned: c('TEACHER_SIGNED'),
      teacherReturned: c('TEACHER_RETURNED'),
      parentSent: c('PARENT_SENT'),
      blocked: c('BLOCKED'),
      total: c('total'),
    );
  }

  /// Bulletins PRÊTS à être envoyés aux parents (validation direction +
  /// statuts historiques TEACHER_* issus de l'ancien workflow multi-étapes).
  int get ready =>
      directorSigned + teacherDistributed + teacherSigned + teacherReturned;

  /// ⭐ 2026-12-18 (I2 — fin du workflow multi-étapes) : workflow en 3 états
  ///    — Brouillon → Prêt à être envoyé aux parents → Envoyé parents.
  String get currentStatus {
    if (total == 0) return 'NONE';
    if (parentSent > 0) return 'PARENT_SENT';
    if (ready > 0) return 'READY';
    if (blocked > 0) return 'BLOCKED';
    return 'DRAFT';
  }
}

/// Demande de déverrouillage de saisie.
/// ⭐ 2026-12-10 — champs enrichis (parité avec la page web) : demandeur,
/// matière, type d'évaluation, élèves/matières concernés, réponse direction.
/// ⭐ 2026-12-10 (bis) — colonne « Enseignant » : le nom de l'enseignant À QUI
/// LA CLASSE A ÉTÉ AFFECTÉE (teacher_class_assignments, renvoyé par le backend
/// via assignedTeacherFirstName/LastName) et NON le user connecté.
class UnlockRequest {
  final String id;
  final String? reason;
  final String status;
  final String? className;
  final String? evaluationTitle;
  final String createdAt;
  final String? requestedByName;
  /// ⭐ Enseignant affecté à la classe (colonne du tableau, miroir web).
  final String? assignedTeacherName;
  final String? subjectName;
  final String? evaluationTypeName;
  final String? periodName;
  final String? studentNames;
  final String? subjectNames;
  final String? reviewComment;
  final String? reviewedByName;
  final String? reviewedAt;
  final String? evaluationStatus;

  const UnlockRequest({
    required this.id,
    this.reason,
    required this.status,
    this.className,
    this.evaluationTitle,
    required this.createdAt,
    this.requestedByName,
    this.assignedTeacherName,
    this.subjectName,
    this.evaluationTypeName,
    this.periodName,
    this.studentNames,
    this.subjectNames,
    this.reviewComment,
    this.reviewedByName,
    this.reviewedAt,
    this.evaluationStatus,
  });

  factory UnlockRequest.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> ev =
        json['evaluation'] is Map<String, dynamic> ? json['evaluation'] as Map<String, dynamic> : const {};
    String? requesterName() {
      final String? f = _s(json['requestedByFirstName'] ?? json['requesterFirstName']);
      final String? l = _s(json['requestedByLastName'] ?? json['requesterLastName']);
      final String name = <String>[f ?? '', l ?? ''].where((String p) => p.isNotEmpty).join(' ');
      return name.isEmpty ? null : name;
    }

    String? reviewerName() {
      final String? f = _s(json['reviewedByFirstName'] ?? json['reviewerFirstName']);
      final String? l = _s(json['reviewedByLastName'] ?? json['reviewerLastName']);
      final String name = <String>[f ?? '', l ?? ''].where((String p) => p.isNotEmpty).join(' ');
      return name.isEmpty ? null : name;
    }

    String? assignedTeacher() {
      final String? f = _s(json['assignedTeacherFirstName']);
      final String? l = _s(json['assignedTeacherLastName']);
      final String name = <String>[f ?? '', l ?? ''].where((String p) => p.isNotEmpty).join(' ');
      return name.isEmpty ? null : name;
    }

    return UnlockRequest(
      id: _s(json['id']) ?? '',
      reason: _s(json['reason']),
      status: _s(json['status']) ?? 'PENDING',
      className: _s(cls['name'] ?? json['className']),
      evaluationTitle: _s(ev['title'] ?? json['evaluationTitle']),
      createdAt: _s(json['createdAt'] ?? json['requestedAt']) ?? '',
      requestedByName: requesterName(),
      assignedTeacherName: assignedTeacher(),
      subjectName: _s(json['subjectName']),
      evaluationTypeName: _s(json['evaluationTypeName']),
      periodName: _s(json['periodName']),
      studentNames: _s(json['studentNames']),
      subjectNames: _s(json['subjectNames']),
      reviewComment: _s(json['reviewComment']),
      reviewedByName: reviewerName(),
      reviewedAt: _s(json['reviewedAt']),
      evaluationStatus: _s(json['evaluationStatus']),
    );
  }
}

/// Entrée d'audit du module examens.
class AuditLog {
  final String id;
  final String? action;
  final String? resource;
  final String? userId;
  final String createdAt;
  final String? details;

  const AuditLog({
    required this.id,
    this.action,
    this.resource,
    this.userId,
    required this.createdAt,
    this.details,
  });

  factory AuditLog.fromJson(Map<String, dynamic> json) {
    return AuditLog(
      id: _s(json['id']) ?? '',
      action: _s(json['action']),
      resource: _s(json['resource']),
      userId: _s(json['userId'] ?? json['user']),
      createdAt: _s(json['createdAt']) ?? '',
      details: json['changes'] == null ? null : json['changes'].toString(),
    );
  }
}

/// Examen national fédéré (CEP / BEPC / Bac / CAP).
class NationalExam {
  final String id;
  final String type;
  final String? label;
  final String status;
  final int candidatesCount;

  const NationalExam({
    required this.id,
    required this.type,
    this.label,
    required this.status,
    required this.candidatesCount,
  });

  factory NationalExam.fromJson(Map<String, dynamic> json) {
    return NationalExam(
      id: _s(json['id']) ?? '',
      type: _s(json['type'] ?? json['examType']) ?? '',
      label: _s(json['label'] ?? json['name']),
      status: _s(json['status']) ?? '',
      candidatesCount:
          json['_count'] is Map && (json['_count'] as Map)['candidates'] is num
              ? ((json['_count'] as Map)['candidates'] as num).toInt()
              : _n(json['candidatesCount']).toInt(),
    );
  }
}

// ─── Helpers partagés ────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num _n(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class ExamsRepository {
  ExamsRepository(this._dio);

  final Dio _dio;

  /// ⭐ FIX 2026-12-15 (retour promoteur : « le bouton aperçu / enregistrer
  /// PDF / WhatsApp ne fonctionne pas » sans AUCUNE explication) — dernier
  /// message d'erreur renvoyé par le SERVEUR sur les endpoints bulletins
  /// (generate-pdf, whatsapp-link, send-cloud, send-cloud-group) : les
  /// snackbars du module Bulletins affichent la VRAIE cause (403 « notes non
  /// validées », quota WhatsApp, 500, réseau…) au lieu d'un échec muet.
  String? lastBulletinError;

  /// Extrait le message d'erreur lisible d'une exception Dio (réponse JSON
  /// {message} | {error}, corps texte court, sinon un libellé réseau générique).
  static String? serverMessageOf(Object e) {
    if (e is DioException) {
      final dynamic d = e.response?.data;
      if (d is Map<String, dynamic>) {
        final dynamic msg = d['message'] ?? d['error'];
        if (msg is String && msg.trim().isNotEmpty) return msg.trim();
        if (msg is List && msg.isNotEmpty) return msg.join(' ').trim();
      } else if (d is String) {
        final String t = d.trim();
        if (t.isNotEmpty && t.length < 400 && !t.startsWith('<')) return t;
      }
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return 'Délai dépassé — la connexion réseau est trop lente, réessayez.';
        case DioExceptionType.connectionError:
          return 'Connexion au serveur impossible — vérifiez le réseau.';
        default:
          break;
      }
      return null;
    }
    return null;
  }

  // ── Tableau de bord ──
  // ⭐ Parité web — les endpoints dashboard sont scopés par NIVEAU scolaire
  // (@SchoolLevelId côté API) : on transmet schoolLevelId + language
  // (piste déduite du niveau) comme le web via son interceptor
  // x-school-level-id.
  Future<Map<String, dynamic>?> dashboardKpi(String year,
          {String? schoolLevelId, String? language}) =>
      _get('/institutional-exams/dashboard/kpi', query: <String, dynamic>{
        'academicYearId': year,
        'schoolLevelId': schoolLevelId,
        'language': language,
      });

  Future<List<Map<String, dynamic>>> completionByClass(String year,
      {String? schoolLevelId, String? language}) async =>
      _asMapList(await _getRaw('/institutional-exams/dashboard/completion-by-class',
          query: <String, dynamic>{
            'academicYearId': year,
            'schoolLevelId': schoolLevelId,
            'language': language,
          }));

  Future<List<Map<String, dynamic>>> alerts(String year,
      {String? schoolLevelId, String? language}) async =>
      _asMapList(await _getRaw('/institutional-exams/dashboard/alerts',
          query: <String, dynamic>{
            'academicYearId': year,
            'schoolLevelId': schoolLevelId,
            'language': language,
          }));

  Future<List<Map<String, dynamic>>> performanceByLevel(String year) async =>
      _asMapList(await _getRaw('/institutional-exams/dashboard/performance-by-level',
          query: <String, dynamic>{'academicYearId': year}));

  /// ⭐ ORION Insights — moteur de vigilance du tableau de bord examens
  /// (GET /institutional-exams/dashboard/orion-insights). Détecte les
  /// élèves en difficulté (moyenne < seuil) et les retards de saisie (>7j).
  /// Réponse : liste d'insights {type, priority, title, content}.
  Future<List<Map<String, dynamic>>> orionInsights(
    String year,
    String schoolLevelId, {
    String? language,
  }) async =>
      _asMapList(await _getRaw('/institutional-exams/dashboard/orion-insights',
          query: <String, dynamic>{
            'academicYearId': year,
            'schoolLevelId': schoolLevelId,
            'language': language,
          }));

  /// Niveaux scolaires actifs (GET /school-levels) — sélecteur de portée
  /// du module (comme le sélecteur de niveau de l'en-tête web).
  Future<List<Map<String, dynamic>>> schoolLevels() async =>
      _asMapList(await _getRaw('/school-levels'));

  /// Moyenne pondérée globale (agrégation contrôlée /general/weighted-average).
  Future<Map<String, dynamic>?> weightedAverage(String year) =>
      _get('/general/weighted-average',
          query: <String, dynamic>{'academicYearId': year});

  // ── Référentiels ──
  Future<List<ExamEvaluation>> evaluations(
    String year, {
    String? classId,
    String? periodId,
    String? status,
    String? evaluationTypeId,
    String? schoolLevelId,
    String? language,
  }) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
      '/institutional-exams/evaluations',
      query: <String, dynamic>{
        'academicYearId': year,
        'classId': classId,
        'periodId': periodId,
        'status': status,
        'evaluationTypeId': evaluationTypeId,
        'schoolLevelId': schoolLevelId,
        'language': language,
      },
    ));
    return rows.map(ExamEvaluation.fromJson).toList();
  }

  Future<List<ExamEvaluationType>> evaluationTypes(String year) async {
    final dynamic data = await _getRaw('/institutional-exams/config/evaluation-types',
        query: <String, dynamic>{'academicYearId': year});
    final Map<String, dynamic>? map = data is Map<String, dynamic> ? data : null;
    final List<Map<String, dynamic>> rows =
        _asMapList(map?['items'] ?? map?['data'] ?? map?['types'] ?? data);
    return rows.map(ExamEvaluationType.fromJson).toList();
  }

  Future<List<ExamPeriod>> periods(String yearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _getRaw('/settings/academic-years/$yearId/periods'));
    return rows.map(ExamPeriod.fromJson).where((ExamPeriod p) => p.id.isNotEmpty).toList();
  }

  /// Classes paginées (miroir BFF web /api/all-classes — la route
  /// `/all-classes` n'existe pas dans NestJS, on pagine `/classes`).
  /// ⭐ 2026-12-16 (PARITÉ WEB STRICTE) — [schoolLevelId] passé EN QUERY :
  ///    le BFF web (`/api/all-classes`) envoie TOUJOURS un
  ///    `x-school-level-id` explicite (UUID par niveau pour les comptes
  ///    restreints, ALL pour les transverses — route.ts:135-183). Le mobile
  ///    se fiais auparavant au header global `ApiClient.schoolLevelHeaderId`,
  ///    null pour les comptes restreints MULTI-niveaux (secrétaire
  ///    Maternelle+Primaire) et null jusqu'à la résolution du bootstrap →
  ///    `@SchoolLevelId()` renvoyait 400 « School Level ID is required » →
  ///    avalé → « aucune classe » partout (secrétaire). Envoyer le
  ///    schoolLevelId en query supprime le garde-fou header
  ///    (api_client._explicitlyScoped) et restreint serveur-side EXACTEMENT
  ///    comme le web. `AccessScopeGuard` valide la valeur (dans le périmètre).
  Future<List<Map<String, dynamic>>> classes(String year,
      {String? schoolLevelId}) async {
    // 2026-12-16 — _classesPaged est nullable (variante strict) : la
    //    variante permissive conserve son contrat « erreurs → [] ».
    return await _classesPaged(year, schoolLevelId: schoolLevelId,
            strict: false) ??
        const <Map<String, dynamic>>[];
  }

  /// ⭐ 2026-12-16 — Variante STRICTE de `classes` : null = échec
  ///    réseau/serveur (403 périmètre, 400 niveau manquant, 500, timeout)
  ///    — liste vide réelle = [] non null. `classes()` avalait toute erreur
  ///    (_getRaw → null → []) : les onglets examen affichaient « aucune
  ///    classe » / « aucune classe dans ce niveau » pour une PANNE, le même
  ///    mensonge que le web corrige par ses bannières d'erreur BFF.
  Future<List<Map<String, dynamic>>?> classesStrict(String year,
      {String? schoolLevelId}) async {
    return _classesPaged(year, schoolLevelId: schoolLevelId, strict: true);
  }

  Future<List<Map<String, dynamic>>?> _classesPaged(String year,
      {String? schoolLevelId, required bool strict}) async {
    // ⌛ FIX « gris à l'infini » (2026-12-14) : l'ancienne pagination
    //    SÉQUENTIELLE (jusqu'à 20 pages × latence réseau) figeait les onglets
    //    sur leur squelette pendant plusieurs minutes. Page 1 d'abord ; si
    //    elle est pleine, les pages suivantes partent EN PARALLÈLE (bornées
    //    chacune par le timeout 15 s de _getRaw) → total ≈ 2 latences.
    //    ⭐ Variante strict : échec page 1 → null (jamais confondu avec
    //    « école sans classes ») ; échec d'une page > 1 → pages absorbées
    //    comme le web (route.ts:227-230) mais renvoi null si page 1 a
    //    échoué ET aucune page réussie.
    Future<List<Map<String, dynamic>>?> page(int p) async {
      try {
        final Response<dynamic> res = await _dio.get<dynamic>('/classes',
            queryParameters: _clean(<String, dynamic>{
          'academicYearId': year,
          'schoolLevelId': schoolLevelId,
          'limit': '100',
          'page': '$p',
        })).timeout(const Duration(seconds: 15));
        return _asMapList(res.data);
      } catch (_) {
        return null;
      }
    }

    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
    final Set<String> seen = <String>{};
    void absorb(List<Map<String, dynamic>> part) {
      for (final Map<String, dynamic> c in part) {
        final String cid = c['id']?.toString() ?? '';
        if (cid.isNotEmpty && seen.add(cid)) out.add(c);
      }
    }

    final List<Map<String, dynamic>>? first = await page(1);
    if (first == null) {
      // Échec de la page 1 : strict → échec explicite ; avale (legacy) → []
      // uniquement si on n'a AUCUNE preuve que la route existe (comportement
      // historique conservé pour les appelants non migrés).
      return strict ? null : out;
    }
    absorb(first);
    if (first.length < 100) return out;
    final List<Future<List<Map<String, dynamic>>?>> rest = <Future<List<Map<String, dynamic>>?>>[
      for (int pageN = 2; pageN <= 20; pageN++) page(pageN),
    ];
    final List<List<Map<String, dynamic>>?> parts = await Future.wait(rest);
    int okPages = 1;
    for (final List<Map<String, dynamic>>? part in parts) {
      if (part != null) {
        okPages++;
        absorb(part);
      }
    }
    if (strict && okPages == 1 && out.length == 100) {
      // Toutes les pages suivantes ont échoué alors que la page 1 était
      // pleine → réponse tronquée, on ne peut pas garantir la liste.
      return null;
    }
    return out;
  }

  Future<List<ClassSubject>> classSubjects(String year) async {
    final List<Map<String, dynamic>> rows = _asMapList(
        await _getRaw('/pedagogy/class-subjects',
            query: <String, dynamic>{'academicYearId': year}));
    return rows.map(ClassSubject.fromJson).toList();
  }

  // ── Notes ──
  /// ⭐ 2026-12-10 — renvoie `null` si l'API a ÉCHOUÉ (réseau / auth / 500) :
  /// l'onglet Saisie des notes doit afficher une erreur + Réessayer au lieu
  /// d'un faux « Aucun élève trouvé » (l'ancien comportement avalait toute
  /// erreur via _getRaw → liste vide → l'enseignant post-déverrouillage
  /// croyait sa classe vide). Liste vide réelle = résultat [] non null.
  Future<List<GradeRow>?> grades(String evaluationId) async {
    final dynamic data =
        await _getRaw('/institutional-exams/grades/evaluation/$evaluationId');
    if (data == null) return null;
    // Réponse { grades: [...] } ou liste brute.
    final List<Map<String, dynamic>> rows = _asMapList(
        data is Map<String, dynamic> ? data['grades'] ?? data : data);
    return rows.map(GradeRow.fromJson).toList();
  }

  /// Enregistrement en masse des notes — mêmes règles que le web
  /// (POST /institutional-exams/grades/evaluation/:id/bulk).
  /// ⭐ 2026-12-10 — le corps DOIT être le tableau brut (le contrôleur
  /// NestJS attend @Body() grades: any[], exactement comme le web) —
  /// l'ancien wrapper {grades: [...]} provoquait une erreur 500.
  /// Le payload inclut isAbsent + absenceType (ABSENT / SICK = malade).
  Future<bool> saveGrades(
    String evaluationId,
    List<Map<String, dynamic>> grades,
  ) async {
    try {
      await _dio.post<dynamic>(
        '/institutional-exams/grades/evaluation/$evaluationId/bulk',
        data: grades,
      ).timeout(const Duration(seconds: 30));
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── Cycle de vie d'une évaluation ──
  Future<bool> openEvaluation(String id) => _action(
      () => _dio.post<dynamic>('/institutional-exams/evaluations/$id/open'));
  Future<bool> submitEvaluation(String id) => _action(
      () => _dio.patch<dynamic>('/institutional-exams/evaluations/$id/submit'));
  Future<bool> validateEvaluation(String id) => _action(
      () => _dio.patch<dynamic>('/institutional-exams/evaluations/$id/validate'));
  Future<bool> cancelEvaluation(String id, String reason) => _action(
      () => _dio.post<dynamic>('/institutional-exams/evaluations/$id/cancel',
          data: <String, dynamic>{'reason': reason}));

  // ── ⭐ 2026-12-16 (PARITÉ WEB — registre/page.tsx:785-802) — Coefficient
  //    d'une matière éditable depuis le registre secondaire (4e → Terminale) :
  //    PUT /subjects/:id { coefficient } — même route, mêmes bornes 1..10
  //    (clamp web Number(coefficient)||1, min 1 max 10). Retourne le message
  //    d'erreur exact du serveur (null = succès) — jamais un échec avalé.
  Future<String?> updateSubjectCoefficient(String subjectId, num coefficient) async {
    try {
      await _dio.put<dynamic>(
        '/subjects/$subjectId',
        data: <String, dynamic>{'coefficient': coefficient},
      ).timeout(const Duration(seconds: 15));
      return null;
    } catch (e) {
      return '$e';
    }
  }

  // ── ⭐ 2026-12-12 — RATTRAPAGE absence/maladie (onglet après Déverrouillage) ──
  // Le rattrapage est une action OFFICIELLE nécessitant le serveur (à la
  // validation, la note est REPORTÉE dans le Grade original → registre /
  // bulletins auto) → pas de fallback offline, messages d'erreur honnêtes.
  /// Fiches de rattrapage pour N évaluations — SEULS les élèves marqués
  /// ABSENT/SICK en session normale. null = échec API (erreur explicite).
  Future<Map<String, RetakeSheetData>?> retakeSheets(List<String> evaluationIds) async {
    if (evaluationIds.isEmpty) return const <String, RetakeSheetData>{};
    final dynamic data = await _getRaw('/institutional-exams/retakes/evaluations',
        query: <String, dynamic>{'ids': evaluationIds.join(',')});
    if (data == null || data is! Map<String, dynamic>) return null;
    final Map<String, RetakeSheetData> out = <String, RetakeSheetData>{};
    data.forEach((String key, dynamic value) {
      if (value is Map<String, dynamic>) {
        out[key] = RetakeSheetData.fromJson(key, value);
      }
    });
    return out;
  }

  /// Comptes d'élèves éligibles (ABSENT/SICK) par évaluation — badges.
  Future<Map<String, int>?> retakeEligibleCounts(List<String> evaluationIds) async {
    if (evaluationIds.isEmpty) return const <String, int>{};
    final dynamic data = await _getRaw('/institutional-exams/retakes/eligible-counts',
        query: <String, dynamic>{'ids': evaluationIds.join(',')});
    if (data == null || data is! Map<String, dynamic>) return null;
    final Map<String, int> out = <String, int>{};
    data.forEach((String key, dynamic value) {
      if (value is num) out[key] = value.toInt();
    });
    return out;
  }

  /// Saisie enseignant DRAFT (corps = tableau brut, même règle que saveGrades).
  Future<bool> saveRetakes(String evaluationId, List<Map<String, dynamic>> retakes) async {
    try {
      await _dio.post<dynamic>(
        '/institutional-exams/retakes/evaluation/$evaluationId/bulk',
        data: retakes,
      ).timeout(const Duration(seconds: 30));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// ⭐ VALIDATION ENSEIGNANTE DIRECTE — AUCUNE demande de déverrouillage :
  /// la séance de rattrapage est finie, on valide, la fiche se verrouille et
  /// la note se reporte automatiquement dans le registre / les bulletins.
  /// Retourne le message d'erreur EXACT du backend (null = succès).
  Future<String?> validateRetakes(String evaluationId) async {
    try {
      await _dio.patch<dynamic>(
        '/institutional-exams/retakes/evaluation/$evaluationId/validate',
        data: const <String, dynamic>{},
      ).timeout(const Duration(seconds: 30));
      return null;
    } on DioException catch (e) {
      return _unlockErrorMessage(e, fallback: 'Validation impossible — vérifiez la connexion puis réessayez.');
    } catch (_) {
      return 'Validation impossible — vérifiez la connexion puis réessayez.';
    }
  }

  /// Modification APRÈS validation — ADMINISTRATION SEULE (exams.validate) :
  /// réapplique immédiatement au Grade original (registre/bulletins).
  Future<String?> adminUpdateRetakes(String evaluationId, List<Map<String, dynamic>> retakes) async {
    try {
      await _dio.patch<dynamic>(
        '/institutional-exams/retakes/evaluation/$evaluationId/admin-update',
        data: retakes,
      ).timeout(const Duration(seconds: 30));
      return null;
    } on DioException catch (e) {
      return _unlockErrorMessage(e, fallback: 'Modification impossible — réservée à l\u2019administration.');
    } catch (_) {
      return 'Modification impossible — réservée à l\u2019administration.';
    }
  }

  /// Création d'évaluation (miroir du modal web).
  Future<bool> createEvaluation(Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>('/institutional-exams/evaluations', data: body));

  // ── Déverrouillage ──
  // ⭐ FIX 2026-12-10 — trois corrections du flux « demande de déverrouillage » :
  //   1. approve/reject : le backend déclare @Patch(':id/approve') et
  //      @Patch(':id/reject') — l'ancien POST recevait un 404 → le directeur
  //      ne pouvait JAMAIS traiter une demande depuis le mobile.
  //   2. reject exige un motif (reviewComment, min 5 caractères) — on le
  //      transmet dans le corps.
  //   3. requestUnlock : côté ENSEIGNANT, envoi de la demande
  //      (POST /institutional-exams/evaluations/:id/unlock-request — même
  //      endpoint que le modal web UnlockRequestModal).
  /// ⭐ SCOPÉ niveau + piste (miroir web : filtres schoolLevelId/language
  /// du contrôleur unlock-requests — les sections EN partagent le
  /// schoolLevelId FR → filtre language indispensable).
  Future<List<UnlockRequest>> unlockRequests(
    String year, {
    String? schoolLevelId,
    String? language,
  }) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/institutional-exams/unlock-requests',
        query: <String, dynamic>{
          'academicYearId': year,
          'schoolLevelId': schoolLevelId,
          'language': language,
        }));
    return rows.map(UnlockRequest.fromJson).toList();
  }

  /// ⭐ 2026-12-16 — Variante STRICTE : null = échec réseau/serveur (miroir
  /// web : la page unlock-requests affiche une bannière d'erreur — jamais un
  /// faux « aucune demande »).
  Future<List<UnlockRequest>?> unlockRequestsStrict(
    String year, {
    String? schoolLevelId,
    String? language,
  }) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
          '/institutional-exams/unlock-requests',
          queryParameters:
              _clean(<String, dynamic>{
            'academicYearId': year,
            'schoolLevelId': schoolLevelId,
            'language': language,
          }))
          .timeout(const Duration(seconds: 30));
      final List<Map<String, dynamic>> rows = _asMapList(res.data);
      return rows.map(UnlockRequest.fromJson).toList();
    } catch (_) {
      return null;
    }
  }

  /// Demande de déverrouillage envoyée par l'ENSEIGNANT (notes verrouillées
  /// après soumission/validation). Retourne un message d'erreur éventuel
  /// (null = succès).
  Future<String?> requestUnlock(
    String evaluationId,
    String reason, {
    List<String> studentIds = const <String>[],
    List<String> subjectIds = const <String>[],
    String? studentNames,
    String? subjectNames,
  }) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/institutional-exams/evaluations/$evaluationId/unlock-request',
        data: <String, dynamic>{
          'reason': reason,
          'studentIds': studentIds,
          'subjectIds': subjectIds,
          if (studentNames != null) 'studentNames': studentNames,
          if (subjectNames != null) 'subjectNames': subjectNames,
        },
      ).timeout(const Duration(seconds: 30));
      final dynamic d = res.data;
      // Le backend répond { success: false, message: ... } si déjà PENDING.
      if (d is Map<String, dynamic> && d['success'] == false) {
        return _s(d['message']) ?? 'Une demande est déjà en attente pour cette évaluation.';
      }
      return null;
    } on DioException catch (e) {
      final dynamic data = e.response?.data;
      if (data is Map<String, dynamic>) {
        final dynamic msg = data['message'];
        if (msg is String && msg.isNotEmpty) return msg;
        if (msg is List && msg.isNotEmpty) return msg.join(' — ');
      }
      return 'Envoi impossible — vérifiez la connexion puis réessayez.';
    } catch (_) {
      return 'Envoi impossible — vérifiez la connexion puis réessayez.';
    }
  }

  /// Approbation — commentaire optionnel transmis à l'enseignant
  /// (miroir web : reviewComment optionnel à l'approbation).
  /// ⭐ 2026-12-11 — retourne le message d'erreur EXACT du backend
  /// (null = succès) au lieu d'un booléen muet : la direction voit la
  /// vraie cause d'échec (403 périmètre, 400 statut, réseau…).
  Future<String?> approveUnlock(String id, {String? comment}) async {
    try {
      await _dio.patch<dynamic>(
        '/institutional-exams/unlock-requests/$id/approve',
        data: <String, dynamic>{
          if (comment != null && comment.isNotEmpty) 'reviewComment': comment,
        },
      ).timeout(const Duration(seconds: 30));
      return null;
    } on DioException catch (e) {
      return _unlockErrorMessage(e, fallback: 'Déverrouillage impossible — vérifiez la connexion puis réessayez.');
    } catch (_) {
      return 'Déverrouillage impossible — vérifiez la connexion puis réessayez.';
    }
  }

  /// Rejet AVEC motif obligatoire (le backend exige reviewComment ≥ 5).
  /// ⭐ 2026-12-11 — retourne le message d'erreur EXACT (null = succès).
  Future<String?> rejectUnlock(String id, {String? comment}) async {
    try {
      await _dio.patch<dynamic>(
        '/institutional-exams/unlock-requests/$id/reject',
        data: <String, dynamic>{'reviewComment': comment ?? ''},
      ).timeout(const Duration(seconds: 30));
      return null;
    } on DioException catch (e) {
      return _unlockErrorMessage(e, fallback: 'Rejet impossible — vérifiez la connexion puis réessayez.');
    } catch (_) {
      return 'Rejet impossible — vérifiez la connexion puis réessayez.';
    }
  }

  /// Extrait le message d'erreur renvoyé par l'API (message string ou liste
  /// de validations NestJS) ; repli générique si rien de lisible.
  String _unlockErrorMessage(DioException e, {required String fallback}) {
    final dynamic data = e.response?.data;
    if (data is Map<String, dynamic>) {
      final dynamic msg = data['message'] ?? data['error'];
      if (msg is String && msg.isNotEmpty) return msg;
      if (msg is List && msg.isNotEmpty) return msg.join(' — ');
    }
    final int? status = e.response?.statusCode;
    if (status != null) return '$fallback [HTTP $status]';
    return fallback;
  }

  /// ⭐ 2026-12-10 — TOUT DÉVERROUILLER (endpoint bulk-approve). Le backend
  /// traite les demandes UNE PAR UNE, DANS L'ORDRE (séquentiel) : chaque
  /// évaluation concernée repasse en OPEN_FOR_GRADING.
  /// ⭐ 2026-12-11 — retourne (traitées, échecs, message d'erreur) : le 3e
  /// élément est non null si l'appel HTTP lui-même a échoué (404/403/réseau).
  /// ⭐ FIX 2026-12-14 « Tout déverrouiller ne fonctionne pas » : en cas
  /// d'échec HTTP du POST bulk (route, réseau, forme de réponse), REPLI
  /// SÉQUENTIEL automatique sur PATCH :id/approve — le chemin individuel
  /// prouvé fonctionnel, identique à la boucle interne du backend
  /// (SELECT → UPDATE → réouverture OPEN_FOR_GRADING). Le bouton ne peut
  /// plus rester sans effet.
  Future<(int, int, String?)> bulkApproveUnlocks(List<String> ids, {String? comment}) async {
    String? httpError;
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>('/institutional-exams/unlock-requests/bulk-approve',
              data: <String, dynamic>{
                'ids': ids,
                if (comment != null && comment.isNotEmpty) 'reviewComment': comment,
              })
          .timeout(const Duration(seconds: 60));
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) {
        final int ok = (d['approvedCount'] as num?)?.toInt() ??
            (d['approved'] is List ? (d['approved'] as List).length : 0);
        final int fail = (d['failedCount'] as num?)?.toInt() ?? 0;
        return (ok, fail, null);
      }
      httpError = 'Réponse inattendue du serveur.';
    } on DioException catch (e) {
      httpError = _unlockErrorMessage(e,
          fallback: 'Tout déverrouiller impossible — vérifiez la connexion puis réessayez.');
    } catch (_) {
      httpError = 'Tout déverrouiller impossible — vérifiez la connexion puis réessayez.';
    }
    // ⭐ REPLI séquentiel (chemin individuel).
    int ok = 0;
    int fail = 0;
    for (final String id in ids) {
      if (id.isEmpty) {
        fail++;
        continue;
      }
      try {
        await _dio
            .patch<dynamic>('/institutional-exams/unlock-requests/$id/approve',
                data: <String, dynamic>{
                  if (comment != null && comment.isNotEmpty) 'reviewComment': comment,
                })
            .timeout(const Duration(seconds: 30));
        ok++;
      } catch (_) {
        fail++;
      }
    }
    if (ok > 0) return (ok, fail, null);
    return (0, fail, httpError);
  }

  /// ⭐ 2026-12-10 — TOUT REJETER (endpoint bulk-reject) — motif obligatoire
  /// (≥ 5 caractères), appliqué à chaque demande. Traitement séquentiel
  /// côté backend. Aucune évaluation n'est rouverte.
  /// ⭐ 2026-12-11 — retourne (traitées, échecs, message d'erreur).
  /// ⭐ FIX 2026-12-14 — même repli séquentiel que bulkApproveUnlocks
  /// (PATCH :id/reject — chemin individuel prouvé).
  Future<(int, int, String?)> bulkRejectUnlocks(List<String> ids, String comment) async {
    String? httpError;
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>('/institutional-exams/unlock-requests/bulk-reject',
              data: <String, dynamic>{'ids': ids, 'reviewComment': comment})
          .timeout(const Duration(seconds: 60));
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) {
        final int ok = (d['rejectedCount'] as num?)?.toInt() ??
            (d['rejected'] is List ? (d['rejected'] as List).length : 0);
        final int fail = (d['failedCount'] as num?)?.toInt() ?? 0;
        return (ok, fail, null);
      }
      httpError = 'Réponse inattendue du serveur.';
    } on DioException catch (e) {
      httpError = _unlockErrorMessage(e,
          fallback: 'Tout rejeter impossible — vérifiez la connexion puis réessayez.');
    } catch (_) {
      httpError = 'Tout rejeter impossible — vérifiez la connexion puis réessayez.';
    }
    int ok = 0;
    int fail = 0;
    for (final String id in ids) {
      if (id.isEmpty) {
        fail++;
        continue;
      }
      try {
        await _dio
            .patch<dynamic>('/institutional-exams/unlock-requests/$id/reject',
                data: <String, dynamic>{'reviewComment': comment})
            .timeout(const Duration(seconds: 30));
        ok++;
      } catch (_) {
        fail++;
      }
    }
    if (ok > 0) return (ok, fail, null);
    return (0, fail, httpError);
  }

  // ── Bulletins ──
  Future<Map<String, dynamic>?> workflowStatus(String classId, String periodId) =>
      _get('/institutional-exams/bulletins/class/$classId/workflow-status',
          query: <String, dynamic>{'periodId': periodId});

  Future<bool> generateBulletins(String classId, String periodId) => _action(
      () => _dio.post<dynamic>('/institutional-exams/bulletins/class/$classId/generate',
          data: <String, dynamic>{'periodId': periodId}));

  /// ⭐ 2026-12-18 (I2 — fin du workflow multi-étapes) : c'est LE bouton
  ///    unique « Prêt à être envoyé aux parents ». [signature] est
  ///    OPTIONNELLE — sans signature dessinée, le serveur récupère la
  ///    signature de direction enregistrée (Paramètres → Ma signature) et
  ///    appose automatiquement celle du titulaire.
  Future<bool> directorSignBulletins(
    String classId,
    String periodId, [
    String signature = '',
    String? evaluationTypeId,
  ]) =>
      _action(() => _dio.post<dynamic>(
          '/institutional-exams/bulletins/class/$classId/director-sign',
          data: <String, dynamic>{
            'periodId': periodId,
            if (signature.isNotEmpty) 'signature': signature,
            if (evaluationTypeId != null) 'evaluationTypeId': evaluationTypeId,
          }));

  Future<bool> sendBulletinsToParents(String classId, String periodId) => _action(
      () => _dio.post<dynamic>(
          '/institutional-exams/bulletins/class/$classId/send-to-parents',
          data: <String, dynamic>{'periodId': periodId}),
      timeout: const Duration(seconds: 70));

  /// ⭐ WhatsApp par élève (parité web) — POST /institutional-exams/bulletins/
  ///    whatsapp-link. Le mobile envoie un corps minimal
  ///    { studentId, periodId, scopeLang } : le backend reconstruit le
  ///    bulletin (fiche ReportCard du workflow, repli notes VALIDÉES —
  ///    fix 2026-12-15), génère le PDF, l'archive et renvoie le lien wa.me
  ///    pré-rempli (message « Bonjour Monsieur/Madame » + lien PDF public).
  ///    Réponse : { url, phone, parentName, hasPhone, message, pdfUrl }.
  ///    ⭐ FIX 2026-12-15 — plus aucun catch muet : la VRAIE cause serveur
  ///    (403 « notes non validées », 500, réseau…) est exposée via
  ///    [lastBulletinError] pour un affichage exact dans les snackbars.
  Future<Map<String, dynamic>?> bulletinWhatsAppLink(Map<String, dynamic> body) async {
    lastBulletinError = null;
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>('/institutional-exams/bulletins/whatsapp-link', data: body)
          .timeout(const Duration(seconds: 120));
      final dynamic data = res.data;
      return data is Map<String, dynamic> ? data : null;
    } catch (e) {
      lastBulletinError = serverMessageOf(e);
      return null;
    }
  }

  /// ⭐ Parité web 2026-12-11 — « Générer PDF » par élève (bouton de la
  ///    fiche bulletin, même bouton que le web) et « Toute la classe » :
  ///    POST /institutional-exams/bulletins/generate-pdf avec le corps
  ///    MINIMAL { studentId, periodId, scopeLang } — depuis le hotfix API du
  ///    même jour, cet endpoint accepte la même hydratation serveur que
  ///    whatsapp-link (ReportCard persistée → payload complet → Puppeteer).
  ///    Renvoie les octets PDF (à partager via ExportService), null sinon —
  ///    la cause exacte est dans [lastBulletinError] (fix 2026-12-15 : fin
  ///    des échecs muets « le bouton ne fonctionne pas » sans explication).
  Future<Uint8List?> bulletinGeneratePdf(Map<String, dynamic> body) async {
    lastBulletinError = null;
    try {
      final Response<dynamic> res = await _dio.post<List<int>>(
        '/institutional-exams/bulletins/generate-pdf',
        data: body,
        options: Options(responseType: ResponseType.bytes),
      ).timeout(const Duration(seconds: 120));
      final dynamic d = res.data;
      return d is Uint8List
          ? d
          : d is List<int>
              ? Uint8List.fromList(d)
              : null;
    } catch (e) {
      lastBulletinError = serverMessageOf(e);
      return null;
    }
  }

  /// ⭐ Parité web 2026-12-11 — ENVOI DIRECT WhatsApp Cloud (API officielle
  ///    Meta, modèle approuvé bulletin_disponible) — POST
  ///    /institutional-exams/bulletins/whatsapp-send-cloud. Réponse :
  ///    { success, status?, parentName?, phone?, error? }.
  ///    Erreur transport : [lastBulletinError] renseigné (fix 2026-12-15).
  Future<Map<String, dynamic>?> bulletinWhatsAppSendCloud(Map<String, dynamic> body) async {
    lastBulletinError = null;
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>('/institutional-exams/bulletins/whatsapp-send-cloud', data: body)
          .timeout(const Duration(seconds: 120));
      final dynamic data = res.data;
      return data is Map<String, dynamic> ? data : null;
    } catch (e) {
      lastBulletinError = serverMessageOf(e);
      return null;
    }
  }

  /// ⭐ Parité web (LOT 225) — ENVOI GROUPÉ WhatsApp Cloud de la classe —
  ///    POST /institutional-exams/bulletins/whatsapp-send-cloud-group.
  ///    Réponse : { success, started?, jobId?, status?, excludedNoPhone?, message?, error? }.
  ///    Erreur transport : [lastBulletinError] renseigné (fix 2026-12-15).
  Future<Map<String, dynamic>?> bulletinWhatsAppSendCloudGroup(Map<String, dynamic> body) async {
    lastBulletinError = null;
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>('/institutional-exams/bulletins/whatsapp-send-cloud-group', data: body)
          .timeout(const Duration(seconds: 60));
      final dynamic data = res.data;
      return data is Map<String, dynamic> ? data : null;
    } catch (e) {
      lastBulletinError = serverMessageOf(e);
      return null;
    }
  }

  /// ⭐ Parité web (LOT 226) — PROGRESSION de l'envoi groupé WhatsApp Cloud —
  ///    GET /institutional-exams/bulletins/whatsapp-send-cloud-group/progress/:jobId.
  ///    Réponse : { status: 'running'|'done', total, processed, percent, sent,
  ///    failed, invalidCount, invalid[], failedDetails[], excludedNoPhone[],
  ///    currentStudent, message }. Erreur transport : [lastBulletinError].
  Future<Map<String, dynamic>?> bulletinWhatsAppSendCloudGroupProgress(String jobId) async {
    lastBulletinError = null;
    try {
      final Response<dynamic> res = await _dio
          .get<dynamic>('/institutional-exams/bulletins/whatsapp-send-cloud-group/progress/$jobId')
          .timeout(const Duration(seconds: 20));
      final dynamic data = res.data;
      return data is Map<String, dynamic> ? data : null;
    } catch (e) {
      lastBulletinError = serverMessageOf(e);
      return null;
    }
  }

  // ── ⭐ Parité web — sous-onglet « Critères d'envoi » des bulletins ──

  /// GET /institutional-exams/bulletins/sending-criteria → critères actuels.
  Future<Map<String, dynamic>?> sendingCriteria() async {
    try {
      final Response<dynamic> res = await _dio
          .get<dynamic>('/institutional-exams/bulletins/sending-criteria')
          .timeout(const Duration(seconds: 20));
      final dynamic data = res.data;
      return data is Map<String, dynamic> ? data : null;
    } catch (_) {
      return null;
    }
  }

  /// PATCH /institutional-exams/bulletins/sending-criteria — mêmes 9 champs
  /// que le web (blockIfArrears … customMessage).
  Future<bool> saveSendingCriteria(Map<String, dynamic> criteria) async {
    try {
      await _dio.patch<dynamic>(
        '/institutional-exams/bulletins/sending-criteria',
        data: criteria,
      ).timeout(const Duration(seconds: 20));
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── ⭐ Parité web — sous-onglet « Bulletins reçus » (enseignants) ──

  /// GET /institutional-exams/bulletins/teacher-bulletins?periodId=…
  /// → { bulletins: [...] } — bulletins envoyés aux enseignants titulaires.
  Future<List<Map<String, dynamic>>> teacherBulletins(String periodId) async {
    try {
      final dynamic data = await _getRaw('/institutional-exams/bulletins/teacher-bulletins',
          query: <String, dynamic>{'periodId': periodId});
      if (data is Map<String, dynamic>) {
        return _asMapList(data['bulletins'] ?? const <dynamic>[]);
      }
      return _asMapList(data);
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  /// ⭐ 2026-12-18 (I2) — teacher-sign / teacher-return SUPPRIMÉS : la
  ///    signature de l'enseignant est appliquée AUTOMATIQUEMENT côté serveur
  ///    (autoApplyTeacherSignature) dès la validation de la direction.

  /// ⭐ Parité moyennes bulletins — grilles de notes pour N évaluations en
  /// UN SEUL appel (miroir getGradingSheetsBatch web — chunké 40 ids, même
  /// endpoint GET /institutional-exams/grades/evaluations?ids=a,b,c).
  Future<Map<String, List<GradeRow>>> gradesBatch(List<String> evaluationIds) async {
    final List<String> ids =
        evaluationIds.map((String e) => e).toSet().where((String e) => e.isNotEmpty).toList();
    final Map<String, List<GradeRow>> out = <String, List<GradeRow>>{};
    if (ids.isEmpty) return out;
    // ⌛ FIX « gris à l'infini » (2026-12-14) : chunks traités EN PARALLÈLE
    //    (l'ancienne boucle séquentielle multipliait la latence par chunk) ;
    //    chaque chunk est borné par le timeout 15 s de _getRaw.
    final List<String> chunks = <String>[
      for (int i = 0; i < ids.length; i += 40)
        ids.sublist(i, i + 40 > ids.length ? ids.length : i + 40).join(','),
    ];
    final List<dynamic> results =
        await Future.wait<dynamic>(<Future<dynamic>>[
      for (final String chunk in chunks)
        _getRaw('/institutional-exams/grades/evaluations',
            query: <String, dynamic>{'ids': chunk}),
    ]);
    for (final dynamic data in results) {
      if (data is Map<String, dynamic>) {
        data.forEach((String key, dynamic value) {
          final List<Map<String, dynamic>> rows = _asMapList(value);
          out[key] = rows.map(GradeRow.fromJson).toList();
        });
      }
      // chunk en échec : les évaluations du chunk restent absentes (—)
    }
    return out;
  }

  /// Liste simple des élèves d'une classe (feuille WhatsApp par élève) —
  /// mêmes endpoints que le module Élèves (`/students?classId=…`).
  Future<List<Map<String, dynamic>>> studentsOfClass(String classId, String year) async {
    try {
      final dynamic raw = await _getRaw('/students', query: <String, dynamic>{
        'academicYearId': year,
        'classId': classId,
        'page': '1',
        'limit': '200',
        'status': 'ACTIVE',
      });
      final List<Map<String, dynamic>> rows = _asMapList(raw);
      return rows;
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  // ── Documents (PV / statistiques — PDF A4 côté backend) ──
  Future<bool> generateProcVerbal(Map<String, dynamic> body) => _action(
      () => _dio.post<dynamic>(
          '/institutional-exams/pv-stats-promotion/proces-verbal',
          data: body),
      timeout: const Duration(seconds: 60));

  Future<bool> generateStatistiques(Map<String, dynamic> body) => _action(
      () => _dio.post<dynamic>(
          '/institutional-exams/pv-stats-promotion/statistiques',
          data: body),
      timeout: const Duration(seconds: 60));

  // ── Distinctions ──
  Future<Map<String, dynamic>?> generateDistinctionBoard(
          String classId, String periodId) async =>
      await _postMap('/institutional-exams/distinctions/generate-board',
          data: <String, dynamic>{'classId': classId, 'periodId': periodId});

  // ── Examens nationaux (Academia Federis) ──
  Future<List<NationalExam>> nationalExams() async {
    final dynamic data = await _getRaw('/federis/school/national-exams');
    final Map<String, dynamic>? map = data is Map<String, dynamic> ? data : null;
    return _asMapList(map?['exams'] ?? map?['data'] ?? data)
        .map(NationalExam.fromJson)
        .toList();
  }

  Future<List<Map<String, dynamic>>> nationalCandidates(String type) async =>
      _asMapList(await _getRaw('/federis/school/national-exams/$type/candidates'));

  // ── Audit ──
  Future<List<AuditLog>> auditLogs(String year, {int limit = 100}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/institutional-exams/audit/logs',
        query: <String, dynamic>{'academicYearId': year, 'limit': '$limit'}));
    return rows.map(AuditLog.fromJson).toList();
  }

  // ── Barèmes (lecture) ──
  Future<List<Map<String, dynamic>>> gradeScales() async =>
      _asMapList(await _getRaw('/institutional-exams/config/grade-scales'));

  // ── Paramètres académiques (panneau 5 sous-onglets — parité web exacte) ──
  // Endpoints du contrôleur `exams/settings` (academic-settings.controller) :
  // liste, création (DRAFT), mise à jour, activation, verrouillage,
  // archivage, duplication — identiques au service web academic-settings.
  Future<List<Map<String, dynamic>>> settingsList(String year) async =>
      _asMapList(await _getRaw('/exams/settings',
          query: <String, dynamic>{'schoolYearId': year}));

  Future<Map<String, dynamic>?> settingsCreate(Map<String, dynamic> body) =>
      _postMap('/exams/settings', data: body);

  Future<Map<String, dynamic>?> settingsUpdate(String id, Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res = await _dio
          .patch<dynamic>('/exams/settings/$id', data: body)
          .timeout(const Duration(seconds: 30));
      return res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> settingsActivate(String id) =>
      _action(() => _dio.post<dynamic>('/exams/settings/$id/activate'));

  Future<bool> settingsLock(String id) =>
      _action(() => _dio.post<dynamic>('/exams/settings/$id/lock'));

  Future<bool> settingsArchive(String id) =>
      _action(() => _dio.post<dynamic>('/exams/settings/$id/archive'));

  Future<bool> settingsDuplicate(String id) =>
      _action(() => _dio.post<dynamic>('/exams/settings/$id/duplicate'));

  // ── Helpers privés ──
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
      {Map<String, dynamic> data = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>(path, data: data)
          .timeout(const Duration(seconds: 60));
      return res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _get(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  /// ⌛ FIX « gris à l'infini » (retour direction 2026-12-14) : timeout DUR
  ///    15 s par appel GET — Future.timeout couvre TOUTE la chaîne
  ///    (intercepteurs, connexion, réception), là où connect/receiveTimeout
  ///    de Dio ne couvrent PAS un intercepteur bloqué avant l'envoi. En cas
  ///    de dépassement → null (même contrat qu'une panne réseau) → les
  ///    onglets affichent leur panneau d'erreur + bouton « Réessayer » au
  ///    lieu d'un squelette Shimmer figé indéfiniment.
  Future<dynamic> _getRaw(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        path,
        queryParameters: _clean(query),
      ).timeout(const Duration(seconds: 15));
      return res.data;
    } catch (_) {
      return null;
    }
  }

  /// GET brut public (payloads PDF bulletins — infos école /context/bootstrap).
  Future<dynamic> rawGet(String path) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path).timeout(const Duration(seconds: 15));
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

  // ⭐ 2026-12-13 (EXAMS-B) — Saisie des notes MULTI-MATIÈRES + registre web.
  /// ⭐ 2026-12-13 (EXAMS-B) — Grilles de notes BRUTES pour N évaluations en
  /// un appel batché (GET /institutional-exams/grades/evaluations?ids=a,b,c,
  /// chunké par 40 — même endpoint que gradesBatch). Contrairement à
  /// gradesBatch, les lignes restent des Maps BRUTES : le service renvoie
  /// score, cm, cp, qualitativeCode, isAbsent, absenceType, comment, gender —
  /// indispensables aux variantes par niveau (primaire CM/CP, maternelle
  /// TS/S/PS, broadsheet EN). null = échec API (erreur explicite côté UI).
  Future<Map<String, List<Map<String, dynamic>>>?> gradingSheetsRaw(
      List<String> evaluationIds) async {
    final List<String> ids = evaluationIds
        .toSet()
        .where((String e) => e.isNotEmpty)
        .toList();
    if (ids.isEmpty) return const <String, List<Map<String, dynamic>>>{};
    final Map<String, List<Map<String, dynamic>>> out =
        <String, List<Map<String, dynamic>>>{};
    // ⌛ FIX « gris à l'infini » (2026-12-14) : chunks EN PARALLÈLE (timeout
    //    15 s par chunk via _getRaw) — plus de somme séquentielle de latences.
    final List<String> chunks = <String>[
      for (int i = 0; i < ids.length; i += 40)
        ids.sublist(i, i + 40 > ids.length ? ids.length : i + 40).join(','),
    ];
    final List<dynamic> results =
        await Future.wait<dynamic>(<Future<dynamic>>[
      for (final String chunk in chunks)
        _getRaw('/institutional-exams/grades/evaluations',
            query: <String, dynamic>{'ids': chunk}),
    ]);
    // ⭐ 2026-12-16 (PARITÉ WEB) — absorption des chunks réussis : le web
    //    dégrade en tableau vide par appel (getGradingSheetsBatch
    //    `.catch(() => ({}))` — registre/page.tsx:641,1428) et gradesBatch
    //    mobile faisait déjà pareil. L'ancien « un chunk échoué ⇒ échec
    //    GLOBAL » affichait « Impossible de charger les notes » pour UN
    //    chunk perdu et bloquait tout le registre. null désormais UNIQUEMENT
    //    si TOUS les chunks ont échoué (panne réelle → message d'erreur UI).
    int okChunks = 0;
    for (final dynamic data in results) {
      if (data is Map<String, dynamic>) {
        okChunks++;
        data.forEach((String key, dynamic value) {
          out[key] = _asMapList(value);
        });
      }
    }
    if (chunks.isNotEmpty && okChunks == 0) return null;
    return out;
  }

  // ⭐ 2026-12-13 (EXAMS-B) — Head Teacher's Report (page 2 du broadsheet EN).
  /// ⭐ 2026-12-13 (EXAMS-B) — Lecture des commentaires par matière :
  /// GET /institutional-exams/evaluations/broadsheet-remarks
  /// ?classId=&periodId=&evaluationTypeId= → { remarks: { subjectId: texte } }.
  Future<Map<String, dynamic>?> broadsheetRemarks(
    String classId,
    String periodId,
    String evaluationTypeId,
  ) async {
    final dynamic data = await _getRaw(
        '/institutional-exams/evaluations/broadsheet-remarks',
        query: <String, dynamic>{
          'classId': classId,
          'periodId': periodId,
          'evaluationTypeId': evaluationTypeId,
        });
    if (data is Map<String, dynamic>) {
      return data['remarks'] is Map<String, dynamic>
          ? data['remarks'] as Map<String, dynamic>
          : const <String, dynamic>{};
    }
    return null;
  }

  // ⭐ 2026-12-13 (EXAMS-B) — Sauvegarde des commentaires par matière.
  /// ⭐ 2026-12-13 (EXAMS-B) — PATCH /institutional-exams/evaluations/
  /// broadsheet-remarks avec le corps { classId, periodId, evaluationTypeId,
  /// remarks } (upsert d'une ligne par classe × période × type — même
  /// endpoint que la page 2 du broadsheet web).
  Future<bool> saveBroadsheetRemarks(
    String classId,
    String periodId,
    String evaluationTypeId,
    Map<String, dynamic> remarks,
  ) async {
    try {
      await _dio.patch<dynamic>(
        '/institutional-exams/evaluations/broadsheet-remarks',
        data: <String, dynamic>{
          'classId': classId,
          'periodId': periodId,
          'evaluationTypeId': evaluationTypeId,
          'remarks': remarks,
        },
      ).timeout(const Duration(seconds: 30));
      return true;
    } catch (_) {
      return false;
    }
  }

  // ⭐ 2026-12-13 (EXAMS-C) — VALIDATION : action détaillée (message EXACT).
  /// ⭐ 2026-12-13 (EXAMS-C) — Valider une évaluation en renvoyant le message
  /// d'erreur EXACT du backend (null = succès) — miroir handleApproveAll web
  /// (PATCH /institutional-exams/evaluations/:id/validate). Le lot « Approuver
  /// tout » de la fiche de validation collecte ces messages et les affiche
  /// (fin des échecs silencieux 403 périmètre / 400 statut / réseau —
  /// hotfix web 2026-11-18 répliqué sur mobile).
  Future<String?> validateEvaluationDetailed(String id) async {
    try {
      await _dio
          .patch<dynamic>('/institutional-exams/evaluations/$id/validate')
          .timeout(const Duration(seconds: 30));
      return null;
    } on DioException catch (e) {
      return _unlockErrorMessage(e,
          fallback: 'Validation impossible — vérifiez la connexion puis réessayez.');
    } catch (_) {
      return 'Validation impossible — vérifiez la connexion puis réessayez.';
    }
  }

  // ⭐ 2026-12-13 (EXAMS-C) — VALIDATION : renvoi détaillé (message EXACT).
  /// ⭐ 2026-12-13 (EXAMS-C) — Renvoyer (annuler) une évaluation avec motif en
  /// renvoyant le message d'erreur EXACT du backend (null = succès) — miroir
  /// handleRejectAll web (POST /institutional-exams/evaluations/:id/cancel
  /// { reason }). Utilisé par « Rejeter tout » et par l'action secondaire
  /// « Renvoyer » de la fiche de validation.
  Future<String?> cancelEvaluationDetailed(String id, String reason) async {
    try {
      await _dio
          .post<dynamic>('/institutional-exams/evaluations/$id/cancel',
              data: <String, dynamic>{'reason': reason})
          .timeout(const Duration(seconds: 30));
      return null;
    } on DioException catch (e) {
      return _unlockErrorMessage(e,
          fallback: 'Renvoi impossible — vérifiez la connexion puis réessayez.');
    } catch (_) {
      return 'Renvoi impossible — vérifiez la connexion puis réessayez.';
    }
  }

  // ⭐ 2026-12-13 (EXAMS-A) — Variante STRICTE de `evaluations` : renvoie
  // null en cas d'échec réseau/serveur (liste vide réelle = [] non null).
  // `evaluations` avale toute erreur (_getRaw → null → []) : le tableau de
  // bord ne pouvait pas distinguer « aucune évaluation » d'un échec et
  // affichait des KPI à zéro sans bannière. Mêmes filtres scopés que le web
  // (getEvaluations : schoolLevelId + language).
  Future<List<ExamEvaluation>?> evaluationsStrict(
    String year, {
    String? classId,
    String? periodId,
    String? status,
    String? evaluationTypeId,
    String? schoolLevelId,
    String? language,
  }) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        '/institutional-exams/evaluations',
        queryParameters: _clean(<String, dynamic>{
          'academicYearId': year,
          'classId': classId,
          'periodId': periodId,
          'status': status,
          'evaluationTypeId': evaluationTypeId,
          'schoolLevelId': schoolLevelId,
          'language': language,
        }),
      ).timeout(const Duration(seconds: 30));
      final List<Map<String, dynamic>> rows = _asMapList(res.data);
      return rows.map(ExamEvaluation.fromJson).toList();
    } catch (_) {
      return null;
    }
  }

  // ⭐ 2026-12-13 (EXAMS-A) — Types d'évaluation SCOPÉS (miroir web
  // academicSettingsService.getActive) : le modal web ne liste PAS tous les
  // types de l'école, il lit le paramétrage ACTIF filtré par niveau + piste
  // (GET /exams/settings/active?schoolYearId=…&levelCode=…&language=… →
  // config.assessmentTypes) et retombe sur les types anglophones par défaut
  // (First CA /20, Second CA /20, Examination /60) si la piste EN n'a aucune
  // configuration. id = CODE (comme le web — le backend accepte le code).
  // Retour null = échec API (l'appelant retombe sur evaluationTypes()).
  Future<List<ExamEvaluationType>?> evaluationTypesScoped(
    String year, {
    String? levelCode,
    String? language,
  }) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        '/exams/settings/active',
        queryParameters: _clean(<String, dynamic>{
          'schoolYearId': year,
          'levelCode': levelCode,
          'language': language,
        }),
      ).timeout(const Duration(seconds: 30));
      final dynamic data = res.data;
      if (data is! Map<String, dynamic>) return null;
      final Map<String, dynamic> config = data['config'] is Map<String, dynamic>
          ? data['config'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final bool isEN = (language ?? '').toUpperCase() == 'EN';
      final num fallbackMax = isEN ? 20 : _n(config['scoreMax'] ?? 20);
      final List<dynamic> rawTypes =
          (config['assessmentTypes'] as List<dynamic>?) ?? const <dynamic>[];
      final List<ExamEvaluationType> types = <ExamEvaluationType>[];
      for (final dynamic t in rawTypes) {
        if (t is! Map) continue;
        final String code = '${t['code'] ?? ''}'.trim();
        if (code.isEmpty) continue;
        types.add(ExamEvaluationType(
          id: code, // ⭐ le CODE comme identifiant (miroir web)
          name: '${t['label'] ?? t['name'] ?? code}',
          code: code,
          // Piste EN : barème PAR CODE (First CA 20 / Second CA 20 / Exam 60).
          defaultMaxScore: _enMaxByCode(code) ?? fallbackMax,
          defaultCoefficient: t['includedInAverage'] == false ? 0 : 1,
        ));
      }
      // Repli piste anglophone sans configuration (miroir EN_EVALUATION_TYPES
      // web — exam-anglophone-config.ts : FCA/SCA/EXAM, coef 1).
      if (isEN && types.isEmpty) {
        return const <ExamEvaluationType>[
          ExamEvaluationType(
              id: 'FCA', name: 'First CA', code: 'FCA',
              defaultMaxScore: 20, defaultCoefficient: 1),
          ExamEvaluationType(
              id: 'SCA', name: 'Second CA', code: 'SCA',
              defaultMaxScore: 20, defaultCoefficient: 1),
          ExamEvaluationType(
              id: 'EXAM', name: 'Examination', code: 'EXAM',
              defaultMaxScore: 60, defaultCoefficient: 1),
        ];
      }
      return types;
    } catch (_) {
      return null;
    }
  }

  /// Barème par code de la piste EN (miroir enMaxByCode web) — null sinon.
  static num? _enMaxByCode(String code) {
    switch (code.toUpperCase()) {
      case 'EXAM':
      case 'EXAMINATION':
        return 60;
      case 'FIRST_CA':
      case 'SECOND_CA':
      case 'FCA':
      case 'SCA':
        return 20;
      default:
        return null;
    }
  }

  // ⭐ 2026-12-13 (EXAMS-A) — Création BULK (miroir web createBulkEvaluations)
  // POST /institutional-exams/evaluations/bulk — une évaluation par
  // classe × matière (subjectsByClass = matières PROPRES à chaque classe,
  // Pédagogie > Matières & Programmes), pour chaque type coché. Le backend
  // résout l'année via le header (@AcademicYearId), comme pour le web.
  // Retour : (succès, nombre créé, message d'erreur éventuel).
  Future<(bool, int, String?)> createBulkEvaluations(
      Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>('/institutional-exams/evaluations/bulk', data: body)
          .timeout(const Duration(seconds: 60));
      final dynamic d = res.data;
      final int created = d is Map<String, dynamic>
          ? ((d['created'] ?? d['count'] ?? 0) as num?)?.toInt() ?? 0
          : 0;
      return (true, created, null);
    } on DioException catch (e) {
      return (
        false,
        0,
        _unlockErrorMessage(e,
            fallback: 'Création impossible — vérifiez la connexion puis réessayez.'),
      );
    } catch (_) {
      return (
        false,
        0,
        'Création impossible — vérifiez la connexion puis réessayez.',
      );
    }
  }

  // ⭐ 2026-12-13 (EXAMS-A) — Modification d'une évaluation (miroir web
  // updateEvaluation) : PATCH /institutional-exams/evaluations/:id —
  // métadonnées uniquement (titre, période, type, dates, barème,
  // coefficient) : notes et statut préservés ; VALIDATED/LOCKED ignorées
  // côté appelant. Retour : message d'erreur éventuel (null = succès).
  Future<String?> updateEvaluation(String id, Map<String, dynamic> body) async {
    try {
      await _dio
          .patch<dynamic>('/institutional-exams/evaluations/$id', data: body)
          .timeout(const Duration(seconds: 30));
      return null;
    } on DioException catch (e) {
      return _unlockErrorMessage(e,
          fallback: 'Modification impossible — vérifiez la connexion puis réessayez.');
    } catch (_) {
      return 'Modification impossible — vérifiez la connexion puis réessayez.';
    }
  }

  // ⭐ 2026-12-13 (EXAMS-A) — Suppression DÉFINITIVE d'une évaluation
  // (miroir web deleteEvaluation) : DELETE /institutional-exams/evaluations/
  // :id — remove() côté serveur : notes + lot de validation + déblocages
  // supprimés, AUCUN résidu CANCELLED. Les VALIDATED portant des notes sont
  // annulées puis supprimées par l'API (« annuler d'abord » automatisé) ;
  // seul LOCKED (délibération) reste protégé. Retour : message (null = succès).
  Future<String?> deleteEvaluation(String id) async {
    try {
      await _dio
          .delete<dynamic>('/institutional-exams/evaluations/$id')
          .timeout(const Duration(seconds: 30));
      return null;
    } on DioException catch (e) {
      return _unlockErrorMessage(e,
          fallback: 'Suppression impossible — vérifiez la connexion puis réessayez.');
    } catch (_) {
      return 'Suppression impossible — vérifiez la connexion puis réessayez.';
    }
  }
}
