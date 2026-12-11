import 'dart:typed_data';

import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository ACADÉMIA FEDERIS (application patronat) — parité 100 % avec le
// portail web `/federis/*` (FederisLayout + 17 pages connectées).
//
// Mobile INDÉPENDANT : appelle directement les mêmes endpoints NestJS que le
// proxy BFF web (`apps/api-server/src/federis/*` — signatures vérifiées le
// 2026-12-11) :
//   federis-patronat.controller.ts  (profil, dashboard, identité, abonnement,
//                                    bureau?, children, schools, checkout)
//   federis-bureau.controller.ts    (patronat/bureau CRUD)
//   federis-users.controller.ts     (patronat/users CRUD + reset-password)
//   federis-subjects.controller.ts  (subjects CRUD + readiness + sync/init)
//   federis-exams.controller.ts     (exams CRUD, centers, rooms, candidates,
//                                    assign-tables, anonymats, excel/*, settings)
//   federis-grades.controller.ts    (subjects d'examen + grades sheet/bulk/
//                                    submit/reopen/registry/releves/live)
//   federis-deliberation.controller.ts (board, deliberation, cases, close,
//                                    publish, public-link, releves/dispatch)
//   federis-pv-stats.controller.ts  (reports/proces-verbal, reports/statistiques)
//   federis-archive.controller.ts   (archives, archives/:yearId)
//   federis-epreuve.controller.ts   (patronat/epreuves CRUD + header + PDF)
//   federis-question-bank.controller.ts
//   federis-saisie.controller.ts    (saisie/me)
// Les exports PDF/Excel sont téléchargés en bytes et partagés (ExportService).
// ═══════════════════════════════════════════════════════════════════════════

// ─── Helpers de parsing tolérants (pattern shop_repository) ──────────────────

String? sOf(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num? nOf(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

int iOf(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

bool bOf(dynamic v) => v == true || v == 'true' || v == 1 || v == '1';

String nameOf(dynamic obj) {
  if (obj is Map<String, dynamic>) {
    final String ln = (obj['lastName'] ?? obj['nom'] ?? '').toString();
    final String fn = (obj['firstName'] ?? obj['prenom'] ?? '').toString();
    final String full = '$ln $fn'.trim();
    if (full.isNotEmpty) return full;
    final String name = (obj['name'] ?? obj['fullName'] ?? '').toString();
    if (name.isNotEmpty) return name;
  }
  return obj?.toString() ?? '';
}

List<Map<String, dynamic>> listOf(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['years'] as List<dynamic>? ??
              data['rows'] as List<dynamic>? ??
              data['requests'] as List<dynamic>? ??
              data['supervisors'] as List<dynamic>? ??
              data['delegations'] as List<dynamic>? ??
              data['logs'] as List<dynamic>? ??
              data['schools'] as List<dynamic>? ??
              data['members'] as List<dynamic>? ??
              data['candidates'] as List<dynamic>? ??
              data['resources'] as List<dynamic>? ??
              data['epreuves'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Modèles ─────────────────────────────────────────────────────────────────

/// Profil patronat — GET /federis/patronat/profile (layout web).
class PatronatProfile {
  final String orgLevel; // NATIONAL | DEPARTEMENTAL | …
  final String userRole;
  final String? logo;
  final String? name;
  final PatronatSubscription subscription;
  const PatronatProfile({
    required this.orgLevel,
    required this.userRole,
    this.logo,
    this.name,
    required this.subscription,
  });

  bool get isNational => orgLevel == 'NATIONAL';
  bool get subscriptionBlocked =>
      subscription.status == 'PENDING_PAYMENT' ||
      subscription.status == 'EXPIRED';

  factory PatronatProfile.fromJson(Map<String, dynamic> j) => PatronatProfile(
        orgLevel: (j['orgLevel'] ?? 'DEPARTEMENTAL').toString(),
        userRole: (j['userRole'] ?? j['userFunction'] ?? '').toString(),
        logo: sOf(j['logo']),
        name: sOf(j['name']),
        subscription: PatronatSubscription.fromJson(
          (j['subscription'] as Map<String, dynamic>?) ?? const <String, dynamic>{},
        ),
      );
}

/// Abonnement — GET /federis/patronat/subscription + settings.
class PatronatSubscription {
  final String status; // ACTIVE | PENDING_PAYMENT | EXPIRED | UNKNOWN
  final String plan; // ESSENTIEL | INSTITUTION
  final String? expiresAt;
  final num? amount;
  const PatronatSubscription({
    required this.status,
    required this.plan,
    this.expiresAt,
    this.amount,
  });

  factory PatronatSubscription.fromJson(Map<String, dynamic> j) =>
      PatronatSubscription(
        status: (j['status'] ?? 'UNKNOWN').toString(),
        plan: (j['plan'] ?? 'ESSENTIEL').toString(),
        expiresAt: sOf(j['expiresAt'] ?? j['endDate']),
        amount: nOf(j['amount'] ?? j['price']),
      );
}

/// Tableau de bord — GET /federis/patronat/dashboard (FederisDashboardPage).
class PatronatDashboard {
  final int schoolsCount;
  final int schoolsLinked;
  final int pendingSchools;
  final int candidatesCount;
  final int examsCount;
  final int activeExams;
  final int bureauMembers;
  final num subscriptionAmount;
  final String? plan;
  final String? status;
  final List<({String label, int value})> stats;
  const PatronatDashboard({
    required this.schoolsCount,
    required this.schoolsLinked,
    required this.pendingSchools,
    required this.candidatesCount,
    required this.examsCount,
    required this.activeExams,
    required this.bureauMembers,
    required this.subscriptionAmount,
    this.plan,
    this.status,
    required this.stats,
  });

  factory PatronatDashboard.fromJson(Map<String, dynamic> j) {
    final List<Map<String, dynamic>> rawStats = listOf(j['stats'] ?? j['kpis']);
    return PatronatDashboard(
      schoolsCount: iOf(j['schoolsCount'] ?? j['totalSchools'] ?? j['schools']),
      schoolsLinked: iOf(j['schoolsLinked'] ?? j['linkedSchools']),
      pendingSchools: iOf(j['pendingSchools'] ?? j['pendingLinks']),
      candidatesCount: iOf(j['candidatesCount'] ?? j['totalCandidates'] ?? j['candidates']),
      examsCount: iOf(j['examsCount'] ?? j['totalExams'] ?? j['exams']),
      activeExams: iOf(j['activeExams']),
      bureauMembers: iOf(j['bureauMembers'] ?? j['membersCount']),
      subscriptionAmount: nOf(j['subscriptionAmount'] ?? j['amount']) ?? 0,
      plan: sOf(j['plan'] ?? j['subscriptionPlan']),
      status: sOf(j['status'] ?? j['subscriptionStatus']),
      stats: rawStats
          .map((Map<String, dynamic> e) => (
                label: (e['label'] ?? e['name'] ?? '').toString(),
                value: iOf(e['value'] ?? e['count']),
              ))
          .toList(),
    );
  }
}

/// Membre du bureau — GET/POST/PATCH/DELETE /federis/patronat/bureau.
class BureauMember {
  final String id;
  final String fullName;
  final String? role; // fonction
  final String? phone;
  final String? email;
  final String? photo;
  const BureauMember({
    required this.id,
    required this.fullName,
    this.role,
    this.phone,
    this.email,
    this.photo,
  });

  factory BureauMember.fromJson(Map<String, dynamic> j) => BureauMember(
        id: (j['id'] ?? '').toString(),
        fullName: nameOf(j) /* couvre member/user/userId */,
        role: sOf(j['role'] ?? j['function'] ?? j['position']),
        phone: sOf(j['phone'] ?? j['phoneNumber']),
        email: sOf(j['email']),
        photo: sOf(j['photo'] ?? j['avatar']),
      );
}

/// Membre de l'équipe — GET/POST/PATCH /federis/patronat/users.
class TeamMember {
  final String id;
  final String fullName;
  final String email;
  final String role; // COORDONNATEUR | SECRETAIRE | …
  final bool isActive;
  final String? createdAt;
  const TeamMember({
    required this.id,
    required this.fullName,
    required this.email,
    required this.role,
    required this.isActive,
    this.createdAt,
  });

  factory TeamMember.fromJson(Map<String, dynamic> j) => TeamMember(
        id: (j['id'] ?? '').toString(),
        fullName: nameOf(j),
        email: (j['email'] ?? '').toString(),
        role: (j['role'] ?? j['function'] ?? '').toString(),
        isActive: j['isActive'] == null ? true : bOf(j['isActive']),
        createdAt: sOf(j['createdAt']),
      );
}

/// Patronat territorial (enfant) — GET/POST /federis/patronat/children.
class TerritorialPatronat {
  final String id;
  final String name;
  final String? subdomain;
  final String? department;
  final String? level; // NATIONAL | DEPARTEMENTAL | …
  final String? status; // ACTIVE | PENDING…
  final int schoolsCount;
  final int candidatesCount;
  const TerritorialPatronat({
    required this.id,
    required this.name,
    this.subdomain,
    this.department,
    this.level,
    this.status,
    required this.schoolsCount,
    required this.candidatesCount,
  });

  factory TerritorialPatronat.fromJson(Map<String, dynamic> j) =>
      TerritorialPatronat(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? j['patronatName'] ?? '').toString(),
        subdomain: sOf(j['subdomain']),
        department: sOf(j['department'] ?? j['departement']),
        level: sOf(j['level'] ?? j['orgLevel']),
        status: sOf(j['status']),
        schoolsCount: iOf(j['schoolsCount'] ?? j['_count']?['schools']),
        candidatesCount: iOf(j['candidatesCount'] ?? j['_count']?['candidates']),
      );
}

/// École rattachée — GET /federis/patronat/schools (+ /detail).
class PatronatSchool {
  final String id; // schoolTenantId / link id
  final String name;
  final String? city;
  final String? department;
  final String status; // JOINED | PENDING | REJECTED | SUSPENDED
  final String? linkedAt;
  final int candidatesCount;
  final String? schoolType;
  final String? directorName;
  final String? phone;
  final String? email;
  const PatronatSchool({
    required this.id,
    required this.name,
    this.city,
    this.department,
    required this.status,
    this.linkedAt,
    required this.candidatesCount,
    this.schoolType,
    this.directorName,
    this.phone,
    this.email,
  });

  factory PatronatSchool.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> school =
        (j['school'] as Map<String, dynamic>?) ?? j;
    return PatronatSchool(
      id: (j['schoolTenantId'] ?? j['id'] ?? '').toString(),
      name: (school['name'] ?? j['name'] ?? '').toString(),
      city: sOf(school['city'] ?? j['city']),
      department: sOf(school['department'] ?? j['department']),
      status: (j['status'] ?? j['linkStatus'] ?? 'JOINED').toString(),
      linkedAt: sOf(j['linkedAt'] ?? j['createdAt']),
      candidatesCount: iOf(j['candidatesCount'] ?? j['_count']?['candidates']),
      schoolType: sOf(school['schoolType'] ?? j['schoolType']),
      directorName: sOf(school['directorName'] ?? j['directorName']),
      phone: sOf(school['phone'] ?? j['phone']),
      email: sOf(school['email'] ?? j['email']),
    );
  }
}

/// Matière du catalogue — GET/POST/PATCH/DELETE /federis/subjects.
class CatalogSubject {
  final String id;
  final String name;
  final String examType; // CEP | BEPC | BACCALAUREAT | CAP
  final String? series; // série Bac
  final num coefficient;
  final bool isActive;
  const CatalogSubject({
    required this.id,
    required this.name,
    required this.examType,
    this.series,
    required this.coefficient,
    required this.isActive,
  });

  factory CatalogSubject.fromJson(Map<String, dynamic> j) => CatalogSubject(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? j['label'] ?? '').toString(),
        examType: (j['examType'] ?? j['exam'] ?? '').toString(),
        series: sOf(j['series'] ?? j['serie']),
        coefficient: nOf(j['coefficient'] ?? j['coef']) ?? 1,
        isActive: j['isActive'] == null ? true : bOf(j['isActive']),
      );
}

/// Examen national — GET/POST /federis/exams + PATCH /:examId.
class FederisExam {
  final String id;
  final String examType; // CEP | BEPC | BACCALAUREAT | CAP
  final String? label;
  final String status; // DRAFT | ACTIVE | CLOSED | ARCHIVED…
  final String? session; // année/session
  final String? startDate;
  final String? endDate;
  final int candidatesCount;
  final int centersCount;
  final int subjectsCount;
  const FederisExam({
    required this.id,
    required this.examType,
    this.label,
    required this.status,
    this.session,
    this.startDate,
    this.endDate,
    required this.candidatesCount,
    required this.centersCount,
    required this.subjectsCount,
  });

  factory FederisExam.fromJson(Map<String, dynamic> j) => FederisExam(
        id: (j['id'] ?? '').toString(),
        examType: (j['examType'] ?? j['type'] ?? '').toString(),
        label: sOf(j['label'] ?? j['name']),
        status: (j['status'] ?? 'DRAFT').toString(),
        session: sOf(j['session'] ?? j['academicYear'] ?? j['year']),
        startDate: sOf(j['startDate']),
        endDate: sOf(j['endDate']),
        candidatesCount: iOf(j['candidatesCount'] ?? j['_count']?['candidates']),
        centersCount: iOf(j['centersCount'] ?? j['_count']?['centers']),
        subjectsCount: iOf(j['subjectsCount'] ?? j['_count']?['subjects']),
      );
}

/// Centre d'examen — GET/POST /federis/exams/:examId/centers.
class FederisCenter {
  final String id;
  final String name;
  final String? code;
  final String? address;
  final String? city;
  final int capacity;
  final List<FederisRoom> rooms;
  const FederisCenter({
    required this.id,
    required this.name,
    this.code,
    this.address,
    this.city,
    required this.capacity,
    required this.rooms,
  });

  factory FederisCenter.fromJson(Map<String, dynamic> j) {
    final List<Map<String, dynamic>> rooms =
        listOf(j['rooms'] ?? j['salles']);
    return FederisCenter(
      id: (j['id'] ?? '').toString(),
      name: (j['name'] ?? j['label'] ?? '').toString(),
      code: sOf(j['code']),
      address: sOf(j['address']),
      city: sOf(j['city']),
      capacity: iOf(j['capacity']),
      rooms: rooms.map(FederisRoom.fromJson).toList(),
    );
  }
}

/// Salle — POST /federis/centers/:centerId/rooms + PATCH /rooms/:roomId.
class FederisRoom {
  final String id;
  final String name;
  final int capacity;
  const FederisRoom({required this.id, required this.name, required this.capacity});

  factory FederisRoom.fromJson(Map<String, dynamic> j) => FederisRoom(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? j['label'] ?? '').toString(),
        capacity: iOf(j['capacity']),
      );
}

/// Candidat — GET/POST /federis/exams/:examId/candidates.
class FederisCandidate {
  final String id;
  final String fullName;
  final String? matricule;
  final String? tableNumber; // numéro de table
  final String? centerName;
  final String? roomName;
  final String? series;
  final String? schoolName;
  final String? status;
  final String? birthDate;
  const FederisCandidate({
    required this.id,
    required this.fullName,
    this.matricule,
    this.tableNumber,
    this.centerName,
    this.roomName,
    this.series,
    this.schoolName,
    this.status,
    this.birthDate,
  });

  factory FederisCandidate.fromJson(Map<String, dynamic> j) =>
      FederisCandidate(
        id: (j['id'] ?? '').toString(),
        fullName: (j['fullName'] ?? nameOf(j)).toString(),
        matricule: sOf(j['matricule'] ?? j['registrationNumber']),
        tableNumber: sOf(j['tableNumber'] ?? j['numeroTable']),
        centerName: sOf(j['centerName'] ?? (j['center'] as Map<String, dynamic>?)?['name']),
        roomName: sOf(j['roomName'] ?? (j['room'] as Map<String, dynamic>?)?['name']),
        series: sOf(j['series'] ?? j['serie']),
        schoolName: sOf(j['schoolName'] ?? (j['school'] as Map<String, dynamic>?)?['name']),
        status: sOf(j['status']),
        birthDate: sOf(j['birthDate'] ?? j['dateOfBirth']),
      );
}

/// Matière d'un examen lancé — GET/POST /federis/exams/:examId/subjects.
class ExamSubject {
  final String id;
  final String name;
  final num coefficient;
  final bool prepared; // épreuve prête
  final String? date;
  final String? time;
  final num? maxScore;
  const ExamSubject({
    required this.id,
    required this.name,
    required this.coefficient,
    required this.prepared,
    this.date,
    this.time,
    this.maxScore,
  });

  factory ExamSubject.fromJson(Map<String, dynamic> j) => ExamSubject(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? j['label'] ?? '').toString(),
        coefficient: nOf(j['coefficient'] ?? j['coef']) ?? 1,
        prepared: j['prepared'] == null ? false : bOf(j['prepared']),
        date: sOf(j['date'] ?? j['examDate']),
        time: sOf(j['time'] ?? j['startTime']),
        maxScore: nOf(j['maxScore'] ?? j['scale']),
      );
}

/// Ligne du registre — GET /federis/exams/:examId/grades/registry.
class RegistryRow {
  final String candidateId;
  final String fullName;
  final String? tableNumber;
  final Map<String, num?> grades; // subjectId → note
  final num total;
  final num average;
  final bool passed;
  final String? mention;
  const RegistryRow({
    required this.candidateId,
    required this.fullName,
    this.tableNumber,
    required this.grades,
    required this.total,
    required this.average,
    required this.passed,
    this.mention,
  });

  factory RegistryRow.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> raw =
        (j['grades'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    return RegistryRow(
      candidateId: (j['candidateId'] ?? j['id'] ?? '').toString(),
      fullName: (j['fullName'] ?? nameOf(j)).toString(),
      tableNumber: sOf(j['tableNumber']),
      grades: raw.map<String, num?>(
          (String k, dynamic v) => MapEntry<String, num?>(k, nOf(v))),
      total: nOf(j['total'] ?? j['totalPoints']) ?? 0,
      average: nOf(j['average'] ?? j['moyenne']) ?? 0,
      passed: bOf(j['passed'] ?? j['admis'] ?? j['isAdmitted']),
      mention: sOf(j['mention']),
    );
  }
}

/// Relevé — GET /federis/exams/:examId/grades/releves.
class FederisReleve {
  final String candidateId;
  final String fullName;
  final String? matricule;
  final num average;
  final bool passed;
  final bool dispatched;
  final String? dispatchedAt;
  const FederisReleve({
    required this.candidateId,
    required this.fullName,
    this.matricule,
    required this.average,
    required this.passed,
    required this.dispatched,
    this.dispatchedAt,
  });

  factory FederisReleve.fromJson(Map<String, dynamic> j) => FederisReleve(
        candidateId: (j['candidateId'] ?? j['id'] ?? '').toString(),
        fullName: (j['fullName'] ?? nameOf(j)).toString(),
        matricule: sOf(j['matricule']),
        average: nOf(j['average'] ?? j['moyenne']) ?? 0,
        passed: bOf(j['passed'] ?? j['admis']),
        dispatched: bOf(j['dispatched'] ?? j['sent']),
        dispatchedAt: sOf(j['dispatchedAt'] ?? j['sentAt']),
      );
}

/// Délibération — GET /exams/:examId/deliberation/board.
class FederisDeliberation {
  final String id;
  final String status; // OPEN | CLOSED | PUBLISHED
  final String? openedAt;
  final String? closedAt;
  final String? publishedAt;
  final int casesCount;
  const FederisDeliberation({
    required this.id,
    required this.status,
    this.openedAt,
    this.closedAt,
    this.publishedAt,
    required this.casesCount,
  });

  factory FederisDeliberation.fromJson(Map<String, dynamic> j) =>
      FederisDeliberation(
        id: (j['id'] ?? '').toString(),
        status: (j['status'] ?? 'OPEN').toString(),
        openedAt: sOf(j['openedAt'] ?? j['createdAt']),
        closedAt: sOf(j['closedAt']),
        publishedAt: sOf(j['publishedAt']),
        casesCount: iOf(j['casesCount'] ?? (j['cases'] as List?)?.length),
      );
}

/// Épreuve recencée — GET/POST/PATCH/DELETE /federis/patronat/epreuves.
class FederisEpreuve {
  final String id;
  final String title;
  final String? examType;
  final String? subjectName;
  final String? year; // session
  final String? fileUrl;
  final String? createdAt;
  const FederisEpreuve({
    required this.id,
    required this.title,
    this.examType,
    this.subjectName,
    this.year,
    this.fileUrl,
    this.createdAt,
  });

  factory FederisEpreuve.fromJson(Map<String, dynamic> j) => FederisEpreuve(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? j['name'] ?? '').toString(),
        examType: sOf(j['examType'] ?? j['exam']),
        subjectName: sOf(j['subjectName'] ?? (j['subject'] as Map<String, dynamic>?)?['name']),
        year: sOf(j['year'] ?? j['session']),
        fileUrl: sOf(j['fileUrl'] ?? j['url']),
        createdAt: sOf(j['createdAt']),
      );
}

/// Ressource banque d'épreuves — GET/DELETE /federis/patronat/question-bank.
class QuestionBankResource {
  final String id;
  final String title;
  final String? examType;
  final String? subjectName;
  final String? year;
  final String? status;
  final String? access; // public | restreint
  final String? createdAt;
  const QuestionBankResource({
    required this.id,
    required this.title,
    this.examType,
    this.subjectName,
    this.year,
    this.status,
    this.access,
    this.createdAt,
  });

  factory QuestionBankResource.fromJson(Map<String, dynamic> j) =>
      QuestionBankResource(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? j['name'] ?? '').toString(),
        examType: sOf(j['examType'] ?? j['exam']),
        subjectName: sOf(j['subjectName'] ?? (j['subject'] as Map<String, dynamic>?)?['name']),
        year: sOf(j['year'] ?? j['session']),
        status: sOf(j['status']),
        access: sOf(j['access'] ?? j['visibility']),
        createdAt: sOf(j['createdAt']),
      );
}

/// Affectation de saisie — GET /federis/saisie/me.
class SaisieAssignment {
  final String examId;
  final String examLabel;
  final String? centerName;
  final String? roomName;
  final String? subjectName;
  final String? status;
  const SaisieAssignment({
    required this.examId,
    required this.examLabel,
    this.centerName,
    this.roomName,
    this.subjectName,
    this.status,
  });

  factory SaisieAssignment.fromJson(Map<String, dynamic> j) =>
      SaisieAssignment(
        examId: (j['examId'] ?? j['exam']?['id'] ?? '').toString(),
        examLabel: (j['examLabel'] ??
                j['exam']?['label'] ??
                j['exam']?['examType'] ??
                '')
            .toString(),
        centerName: sOf(j['centerName'] ?? (j['center'] as Map<String, dynamic>?)?['name']),
        roomName: sOf(j['roomName'] ?? (j['room'] as Map<String, dynamic>?)?['name']),
        subjectName: sOf(j['subjectName'] ?? (j['subject'] as Map<String, dynamic>?)?['name']),
        status: sOf(j['status']),
      );
}

/// Année d'archive — GET /federis/archives.
class ArchiveYear {
  final String id;
  final String label; // 2024-2025…
  final String? closedAt;
  final int examsCount;
  final int candidatesCount;
  const ArchiveYear({
    required this.id,
    required this.label,
    this.closedAt,
    required this.examsCount,
    required this.candidatesCount,
  });

  factory ArchiveYear.fromJson(Map<String, dynamic> j) => ArchiveYear(
        id: (j['id'] ?? '').toString(),
        label: (j['label'] ?? j['year'] ?? j['academicYear'] ?? '').toString(),
        closedAt: sOf(j['closedAt'] ?? j['createdAt']),
        examsCount: iOf(j['examsCount'] ?? j['_count']?['exams']),
        candidatesCount: iOf(j['candidatesCount'] ?? j['_count']?['candidates']),
      );
}

/// Règle de notation — GET/PUT/DELETE /federis/settings/grading-rules.
class GradingRule {
  final String examType;
  final num passMark; // moyenne d'admission
  final num maxAverage;
  final List<({String label, num min, String mention})> mentions;
  const GradingRule({
    required this.examType,
    required this.passMark,
    required this.maxAverage,
    required this.mentions,
  });

  factory GradingRule.fromJson(Map<String, dynamic> j) {
    final List<Map<String, dynamic>> raw = listOf(j['mentions'] ?? j['scale']);
    return GradingRule(
      examType: (j['examType'] ?? '').toString(),
      passMark: nOf(j['passMark'] ?? j['admissionMark'] ?? j['moyenne']) ?? 10,
      maxAverage: nOf(j['maxAverage'] ?? j['maxScore']) ?? 20,
      mentions: raw
          .map((Map<String, dynamic> e) => (
                label: (e['label'] ?? e['name'] ?? '').toString(),
                min: nOf(e['min'] ?? e['minScore']) ?? 0,
                mention: (e['mention'] ?? '').toString(),
              ))
          .toList(),
    );
  }
}

// ─── Repository ──────────────────────────────────────────────────────────────

class PatronatRepository {
  PatronatRepository(this._dio);
  final Dio _dio;

  Future<dynamic> _get(String path,
      {Map<String, dynamic>? query, Options? options}) async {
    final Response<dynamic> res = await _dio.get<dynamic>(path,
        queryParameters: query, options: options);
    return res.data;
  }

  Future<dynamic> _send(String method, String path, {Object? body}) async {
    final Response<dynamic> res = await _dio.request<dynamic>(
      path,
      data: body,
      options: Options(method: method),
    );
    return res.data;
  }

  // ── Profil & shell ────────────────────────────────────────────────────────

  Future<PatronatProfile?> profile() async {
    try {
      final dynamic d = await _get('/federis/patronat/profile');
      if (d is Map<String, dynamic>) return PatronatProfile.fromJson(d);
    } catch (_) {}
    return null;
  }

  Future<PatronatDashboard?> dashboard() async {
    try {
      final dynamic d = await _get('/federis/patronat/dashboard');
      if (d is Map<String, dynamic>) return PatronatDashboard.fromJson(d);
    } catch (_) {}
    return null;
  }

  Future<PatronatSubscription?> subscription() async {
    try {
      final dynamic d = await _get('/federis/patronat/subscription');
      if (d is Map<String, dynamic>) return PatronatSubscription.fromJson(d);
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> identity() async {
    try {
      final dynamic d = await _get('/federis/patronat/identity');
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  Future<void> updateIdentity(Map<String, dynamic> body) =>
      _send('PATCH', '/federis/patronat/identity', body: body);

  /// Journal d'audit (Paramètres).
  Future<List<Map<String, dynamic>>> auditLogs() async {
    try {
      final dynamic d = await _get('/audit-logs');
      return listOf(d);
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  // ── Bureau & Membres ──────────────────────────────────────────────────────

  Future<List<BureauMember>> bureau() async {
    try {
      return (await _get('/federis/patronat/bureau') as dynamic)
          .let<List<BureauMember>>(
              (dynamic d) => listOf(d).map(BureauMember.fromJson).toList());
    } catch (_) {
      return const <BureauMember>[];
    }
  }

  Future<void> addBureauMember(Map<String, dynamic> body) =>
      _send('POST', '/federis/patronat/bureau', body: body);

  Future<void> updateBureauMember(String id, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/patronat/bureau/$id', body: body);

  Future<void> deleteBureauMember(String id) =>
      _send('DELETE', '/federis/patronat/bureau/$id');

  // ── Équipe & Comptes ──────────────────────────────────────────────────────

  Future<List<TeamMember>> users() async {
    try {
      final dynamic d = await _get('/federis/patronat/users');
      return listOf(d).map(TeamMember.fromJson).toList();
    } catch (_) {
      return const <TeamMember>[];
    }
  }

  Future<void> createUser(Map<String, dynamic> body) =>
      _send('POST', '/federis/patronat/users', body: body);

  Future<void> updateUser(String id, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/patronat/users/$id', body: body);

  /// Réinitialisation avec mot de passe fourni (DTO API : {password} 8-72).
  Future<void> resetUserPassword(String id, String password) =>
      _send('POST', '/federis/patronat/users/$id/reset-password',
          body: <String, dynamic>{'password': password});

  /// Délégations nationales (GET /federis/patronat/delegations).
  Future<List<Map<String, dynamic>>> delegations() async {
    try {
      return listOf(await _get('/federis/patronat/delegations'));
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<void> createDelegation(Map<String, dynamic> body) =>
      _send('POST', '/federis/patronat/delegations', body: body);

  Future<void> deleteDelegation(String userId) =>
      _send('DELETE', '/federis/patronat/delegations/$userId');

  // ── Patronats territoriaux ────────────────────────────────────────────────

  Future<List<TerritorialPatronat>> children() async {
    try {
      final dynamic d = await _get('/federis/patronat/children');
      return listOf(d).map(TerritorialPatronat.fromJson).toList();
    } catch (_) {
      return const <TerritorialPatronat>[];
    }
  }

  Future<void> createChild(Map<String, dynamic> body) =>
      _send('POST', '/federis/patronat/children', body: body);

  Future<List<({String id, String label})>> territorialLevels() async {
    try {
      final dynamic d = await _get('/federis/patronat/territorial-levels');
      return listOf(d)
          .map((Map<String, dynamic> e) => (
                id: (e['id'] ?? e['value'] ?? '').toString(),
                label: (e['label'] ?? e['name'] ?? e['value'] ?? '').toString(),
              ))
          .toList();
    } catch (_) {
      return const <({String id, String label})>[];
    }
  }

  // ── Écoles rattachées ─────────────────────────────────────────────────────

  Future<List<PatronatSchool>> schools({String? search, String? status}) async {
    try {
      final dynamic d = await _get('/federis/patronat/schools', query: <String, dynamic>{
        if (search != null && search.isNotEmpty) 'search': search,
        if (status != null && status.isNotEmpty) 'status': status,
      });
      return listOf(d).map(PatronatSchool.fromJson).toList();
    } catch (_) {
      return const <PatronatSchool>[];
    }
  }

  Future<Map<String, dynamic>?> schoolDetail(String schoolTenantId) async {
    try {
      final dynamic d =
          await _get('/federis/patronat/schools/$schoolTenantId/detail');
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  Future<List<PatronatSchool>> schoolsDiscover({String? query}) async {
    try {
      final dynamic d = await _get('/federis/patronat/schools/discover',
          query: <String, dynamic>{if (query != null && query.isNotEmpty) 'q': query});
      return listOf(d).map(PatronatSchool.fromJson).toList();
    } catch (_) {
      return const <PatronatSchool>[];
    }
  }

  Future<void> requestSchoolLink(Map<String, dynamic> body) =>
      _send('POST', '/federis/patronat/schools/request-link', body: body);

  /// Recherche globale des écoles Helm (GET /federis/patronat/schools/search).
  Future<List<PatronatSchool>> schoolsSearch(String query) async {
    try {
      final dynamic d = await _get('/federis/patronat/schools/search',
          query: <String, dynamic>{'q': query});
      return listOf(d).map(PatronatSchool.fromJson).toList();
    } catch (_) {
      return const <PatronatSchool>[];
    }
  }

  /// Réseau officiel (GET /federis/patronat/schools/directory/search).
  Future<List<Map<String, dynamic>>> schoolsDirectorySearch(String query) async {
    try {
      final dynamic d = await _get('/federis/patronat/schools/directory/search',
          query: <String, dynamic>{'q': query});
      return listOf(d);
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  /// École hors Helm (POST /federis/patronat/schools/manual).
  Future<void> createManualSchool(Map<String, dynamic> body) =>
      _send('POST', '/federis/patronat/schools/manual', body: body);

  /// École provisoire (POST /federis/patronat/schools/provisional).
  Future<void> createProvisionalSchool(Map<String, dynamic> body) =>
      _send('POST', '/federis/patronat/schools/provisional', body: body);

  // ── Matières (catalogue) ──────────────────────────────────────────────────

  Future<List<CatalogSubject>> subjects({String? examType}) async {
    try {
      final dynamic d = await _get('/federis/subjects',
          query: <String, dynamic>{if (examType != null) 'examType': examType});
      return listOf(d).map(CatalogSubject.fromJson).toList();
    } catch (_) {
      return const <CatalogSubject>[];
    }
  }

  Future<void> createSubject(Map<String, dynamic> body) =>
      _send('POST', '/federis/subjects', body: body);

  Future<void> updateSubject(String id, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/subjects/$id', body: body);

  Future<void> deleteSubject(String id) =>
      _send('DELETE', '/federis/subjects/$id');

  /// Création en lot — suggestions du jeu officiel
  /// (POST /federis/subjects/bulk, DTO {subjects:[…]}).
  Future<void> bulkCreateSubjects(Map<String, dynamic> body) =>
      _send('POST', '/federis/subjects/bulk', body: body);

  /// Initialise le jeu officiel d'un type (POST /federis/subjects/init).
  Future<void> initCatalogSubjects(String examType, {String? series}) =>
      _send('POST', '/federis/subjects/init', body: <String, dynamic>{
        'examType': examType,
        if (series != null && series.isNotEmpty) 'series': series,
      });

  Future<Map<String, dynamic>?> subjectsReadiness(String examType) async {
    try {
      final dynamic d =
          await _get('/federis/subjects/readiness', query: <String, dynamic>{'examType': examType});
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  // ── Examens nationaux ─────────────────────────────────────────────────────

  Future<List<FederisExam>> exams() async {
    try {
      final dynamic d = await _get('/federis/exams');
      return listOf(d).map(FederisExam.fromJson).toList();
    } catch (_) {
      return const <FederisExam>[];
    }
  }

  Future<FederisExam?> createExam(Map<String, dynamic> body) async {
    try {
      final dynamic d = await _send('POST', '/federis/exams', body: body);
      if (d is Map<String, dynamic>) return FederisExam.fromJson(d);
    } catch (_) {}
    return null;
  }

  Future<void> updateExam(String examId, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/exams/$examId', body: body);

  Future<void> syncExamSubjects(String examId) =>
      _send('POST', '/federis/exams/$examId/subjects/sync');

  // ── Centres, salles & surveillants ────────────────────────────────────────

  Future<List<FederisCenter>> centers(String examId) async {
    try {
      final dynamic d = await _get('/federis/exams/$examId/centers');
      return listOf(d).map(FederisCenter.fromJson).toList();
    } catch (_) {
      return const <FederisCenter>[];
    }
  }

  Future<void> createCenter(String examId, Map<String, dynamic> body) =>
      _send('POST', '/federis/exams/$examId/centers', body: body);

  Future<void> updateCenter(String centerId, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/centers/$centerId', body: body);

  Future<void> createRoom(String centerId, Map<String, dynamic> body) =>
      _send('POST', '/federis/centers/$centerId/rooms', body: body);

  Future<void> updateRoom(String roomId, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/rooms/$roomId', body: body);

  // ── Candidats ─────────────────────────────────────────────────────────────

  Future<List<FederisCandidate>> candidates(String examId, {String? search}) async {
    try {
      final dynamic d = await _get('/federis/exams/$examId/candidates',
          query: <String, dynamic>{if (search != null && search.isNotEmpty) 'search': search});
      return listOf(d).map(FederisCandidate.fromJson).toList();
    } catch (_) {
      return const <FederisCandidate>[];
    }
  }

  Future<void> createCandidate(String examId, Map<String, dynamic> body) =>
      _send('POST', '/federis/exams/$examId/candidates', body: body);

  /// Import de candidats — lignes déjà normalisées côté client
  /// (POST /federis/exams/:examId/candidates/import, DTO {rows:[…]}).
  Future<void> importCandidates(String examId, List<Map<String, dynamic>> rows) =>
      _send('POST', '/federis/exams/$examId/candidates/import',
          body: <String, dynamic>{'rows': rows});

  Future<void> assignCandidateCenter(
      String examId, Map<String, dynamic> body) =>
      _send('POST', '/federis/exams/$examId/candidates/assign-center', body: body);

  Future<void> purgeDuplicateCandidates(String examId) =>
      _send('POST', '/federis/exams/$examId/candidates/purge-duplicates');

  /// Attribution des numéros de table (DTO API : {orderBy?: 'NAME'|'SCHOOL'}).
  Future<void> assignTables(String examId, {String orderBy = 'NAME'}) =>
      _send('POST', '/federis/exams/$examId/assign-tables',
          body: <String, dynamic>{'orderBy': orderBy});

  Future<void> generateAnonymats(String examId) =>
      _send('POST', '/federis/exams/$examId/anonymats/generate');

  Future<Map<String, dynamic>?> schoolLists(String examId) async {
    try {
      final dynamic d = await _get('/federis/exams/$examId/school-lists');
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  // ── Matières d'un examen lancé ────────────────────────────────────────────

  Future<List<ExamSubject>> examSubjects(String examId) async {
    try {
      final dynamic d = await _get('/federis/exams/$examId/subjects');
      return listOf(d).map(ExamSubject.fromJson).toList();
    } catch (_) {
      return const <ExamSubject>[];
    }
  }

  Future<void> initExamSubjects(String examId) =>
      _send('POST', '/federis/exams/$examId/subjects/init');

  Future<void> updateExamSubject(
      String examId, String subjectId, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/exams/$examId/subjects/$subjectId', body: body);

  Future<void> deleteExamSubject(String examId, String subjectId) =>
      _send('DELETE', '/federis/exams/$examId/subjects/$subjectId');

  Future<void> markExamSubjectPrepared(String examId, String subjectId,
      {bool unmark = false}) =>
      _send('POST',
          '/federis/exams/$examId/subjects/$subjectId/${unmark ? 'unmark-prepared' : 'mark-prepared'}');

  // ── Notes et moyennes ─────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> gradeSheet(String examId, {String? subjectId}) async {
    try {
      final dynamic d = await _get('/federis/exams/$examId/grades/sheet',
          query: <String, dynamic>{if (subjectId != null) 'subjectId': subjectId});
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  Future<void> bulkGrades(String examId, Map<String, dynamic> body) =>
      _send('POST', '/federis/exams/$examId/grades/bulk', body: body);

  Future<void> submitGrades(String examId, Map<String, dynamic> body) =>
      _send('POST', '/federis/exams/$examId/grades/submit', body: body);

  Future<void> reopenGrades(String examId) =>
      _send('POST', '/federis/exams/$examId/grades/reopen');

  Future<List<RegistryRow>> gradeRegistry(String examId) async {
    try {
      final dynamic d = await _get('/federis/exams/$examId/grades/registry');
      final List<Map<String, dynamic>> rows = d is Map<String, dynamic>
          ? listOf(d['rows'] ?? d['registry'] ?? d['data'] ?? d)
          : listOf(d);
      return rows.map(RegistryRow.fromJson).toList();
    } catch (_) {
      return const <RegistryRow>[];
    }
  }

  Future<List<FederisReleve>> gradeReleves(String examId) async {
    try {
      final dynamic d = await _get('/federis/exams/$examId/grades/releves');
      final List<Map<String, dynamic>> rows = d is Map<String, dynamic>
          ? listOf(d['releves'] ?? d['rows'] ?? d['data'] ?? d)
          : listOf(d);
      return rows.map(FederisReleve.fromJson).toList();
    } catch (_) {
      return const <FederisReleve>[];
    }
  }

  Future<Map<String, dynamic>?> gradeLive(String examId) async {
    try {
      final dynamic d = await _get('/federis/exams/$examId/grades/live');
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  Future<void> dispatchReleves(String examId) =>
      _send('POST', '/federis/exams/$examId/releves/dispatch');

  // ── Saisie des notes (secrétaire de saisie) ───────────────────────────────

  Future<List<SaisieAssignment>> saisieMe() async {
    try {
      final dynamic d = await _get('/federis/saisie/me');
      final List<Map<String, dynamic>> rows = d is Map<String, dynamic>
          ? listOf(d['assignments'] ?? d['data'] ?? d)
          : listOf(d);
      return rows.map(SaisieAssignment.fromJson).toList();
    } catch (_) {
      return const <SaisieAssignment>[];
    }
  }

  // ── Délibération & relevés ────────────────────────────────────────────────

  Future<Map<String, dynamic>?> deliberationBoard(String examId) async {
    try {
      final dynamic d =
          await _get('/federis/exams/$examId/deliberation/board');
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  Future<void> openDeliberation(String examId, Map<String, dynamic> body) =>
      _send('POST', '/federis/exams/$examId/deliberation', body: body);

  Future<void> updateDeliberationCase(
          String deliberationId, String caseId, Map<String, dynamic> body) =>
      _send('POST', '/federis/deliberations/$deliberationId/cases/$caseId',
          body: body);

  Future<void> closeDeliberation(String deliberationId) =>
      _send('POST', '/federis/deliberations/$deliberationId/close');

  Future<void> publishDeliberation(String deliberationId) =>
      _send('POST', '/federis/deliberations/$deliberationId/publish');

  Future<void> createPublicLink(String examId, Map<String, dynamic> body) =>
      _send('POST', '/federis/exams/$examId/public-link', body: body);

  Future<void> extendPublicLink(String examId, Map<String, dynamic> body) =>
      _send('POST', '/federis/exams/$examId/public-link/extend', body: body);

  Future<void> revokePublicLink(String examId) =>
      _send('POST', '/federis/exams/$examId/public-link/revoke');

  Future<Map<String, dynamic>?> results(String examId) async {
    try {
      final dynamic d = await _get('/federis/exams/$examId/results');
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  // ── Épreuves et documents ─────────────────────────────────────────────────

  Future<List<FederisEpreuve>> epreuves({String? examType}) async {
    try {
      final dynamic d = await _get('/federis/patronat/epreuves',
          query: <String, dynamic>{if (examType != null) 'examType': examType});
      return listOf(d).map(FederisEpreuve.fromJson).toList();
    } catch (_) {
      return const <FederisEpreuve>[];
    }
  }

  Future<void> createEpreuve(Map<String, dynamic> body) =>
      _send('POST', '/federis/patronat/epreuves', body: body);

  Future<void> updateEpreuve(String id, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/patronat/epreuves/$id', body: body);

  Future<void> deleteEpreuve(String id) =>
      _send('DELETE', '/federis/patronat/epreuves/$id');

  Future<Map<String, dynamic>?> epreuvesHeader() async {
    try {
      final dynamic d = await _get('/federis/patronat/epreuves/header');
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  Future<void> updateEpreuvesHeader(Map<String, dynamic> body) =>
      _send('PUT', '/federis/patronat/epreuves/header', body: body);

  Future<Map<String, dynamic>?> epreuvesCatalogue() async {
    try {
      final dynamic d = await _get('/federis/patronat/epreuves/catalogue');
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  // ── Banque d'épreuves ─────────────────────────────────────────────────────

  Future<List<QuestionBankResource>> questionBank() async {
    try {
      final dynamic d = await _get('/federis/patronat/question-bank');
      return listOf(d).map(QuestionBankResource.fromJson).toList();
    } catch (_) {
      return const <QuestionBankResource>[];
    }
  }

  Future<void> createQuestionBankResource(Map<String, dynamic> body) =>
      _send('POST', '/federis/patronat/question-bank', body: body);

  Future<void> updateQuestionBankResource(String id, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/patronat/question-bank/$id', body: body);

  Future<void> deleteQuestionBankResource(String id) =>
      _send('DELETE', '/federis/patronat/question-bank/$id');

  // ── Archives ──────────────────────────────────────────────────────────────

  Future<List<ArchiveYear>> archives() async {
    try {
      final dynamic d = await _get('/federis/archives');
      return listOf(d).map(ArchiveYear.fromJson).toList();
    } catch (_) {
      return const <ArchiveYear>[];
    }
  }

  Future<Map<String, dynamic>?> archiveYear(String yearId) async {
    try {
      final dynamic d = await _get('/federis/archives/$yearId');
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  // ── Paramètres ────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> matriculeSettings() async {
    try {
      final dynamic d = await _get('/federis/settings/matricule');
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return null;
  }

  Future<void> updateMatriculeSettings(Map<String, dynamic> body) =>
      _send('PUT', '/federis/settings/matricule', body: body);

  Future<List<GradingRule>> gradingRules() async {
    try {
      final dynamic d = await _get('/federis/settings/grading-rules');
      return listOf(d).map(GradingRule.fromJson).toList();
    } catch (_) {
      return const <GradingRule>[];
    }
  }

  Future<void> updateGradingRule(String examType, Map<String, dynamic> body) =>
      _send('PUT', '/federis/settings/grading-rules/$examType', body: body);

  Future<void> deleteGradingRule(String examType) =>
      _send('DELETE', '/federis/settings/grading-rules/$examType');

  // ── Surveillants fédéraux (module /federis/supervisors*) ─────────────────

  /// Demandes aux écoles (GET /federis/supervisors/requests).
  Future<List<Map<String, dynamic>>> supervisorRequests() async {
    try {
      return listOf(await _get('/federis/supervisors/requests'));
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<void> createSupervisorRequest(Map<String, dynamic> body) =>
      _send('POST', '/federis/supervisors/requests', body: body);

  Future<void> updateSupervisorRequest(String id, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/supervisors/requests/$id', body: body);

  Future<void> resendSupervisorRequest(String id) =>
      _send('POST', '/federis/supervisors/requests/$id/resend');

  /// Signataires (GET /federis/supervisors/signatories).
  Future<List<Map<String, dynamic>>> supervisorSignatories() async {
    try {
      return listOf(await _get('/federis/supervisors/signatories'));
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  /// Soumissions reçues d'une école (GET /federis/supervisors/requests/:id/submissions).
  Future<List<Map<String, dynamic>>> supervisorSubmissions(String requestId) async {
    try {
      return listOf(await _get('/federis/supervisors/requests/$requestId/submissions'));
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  /// Affectation d'un surveillant (POST /federis/supervisors/requests/:id/assignments).
  Future<void> assignSupervisor(String requestId, Map<String, dynamic> body) =>
      _send('POST', '/federis/supervisors/requests/$requestId/assignments',
          body: body);

  /// Registre des superviseurs (GET /federis/supervisors).
  Future<List<Map<String, dynamic>>> supervisors() async {
    try {
      return listOf(await _get('/federis/supervisors'));
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<void> createSupervisor(Map<String, dynamic> body) =>
      _send('POST', '/federis/supervisors', body: body);

  Future<void> updateSupervisor(String id, Map<String, dynamic> body) =>
      _send('PATCH', '/federis/supervisors/$id', body: body);

  Future<void> deleteSupervisor(String id) =>
      _send('DELETE', '/federis/supervisors/$id');

  // ── Exports (bytes → ExportService) ───────────────────────────────────────

  /// Excel candidats / centres / surveillants — GET /federis/exams/:id/excel/:kind.
  Future<Uint8List?> excelExport(String examId, String kind) async {
    try {
      final Response<dynamic> res = await _dio.get<List<int>>(
        '/federis/exams/$examId/excel/$kind',
        options: Options(responseType: ResponseType.bytes),
      );
      final dynamic d = res.data;
      return d is Uint8List
          ? d
          : d is List<int>
              ? Uint8List.fromList(d)
              : null;
    } catch (_) {
      return null;
    }
  }

  /// Relevé PDF individuel — GET /federis/exams/:id/grades/releves
  /// (query candidateId) — blob.
  Future<Uint8List?> relevePdf(String examId, String candidateId) async {
    try {
      final Response<dynamic> res = await _dio.get<List<int>>(
        '/federis/exams/$examId/grades/releves',
        queryParameters: <String, dynamic>{'candidateId': candidateId},
        options: Options(responseType: ResponseType.bytes),
      );
      final dynamic d = res.data;
      return d is Uint8List
          ? d
          : d is List<int>
              ? Uint8List.fromList(d)
              : null;
    } catch (_) {
      return null;
    }
  }

  /// Tous les relevés PDF — même route sans candidateId (blob).
  Future<Uint8List?> relevesAllPdf(String examId) async {
    try {
      final Response<dynamic> res = await _dio.get<List<int>>(
        '/federis/exams/$examId/grades/releves',
        options: Options(responseType: ResponseType.bytes),
      );
      final dynamic d = res.data;
      return d is Uint8List
          ? d
          : d is List<int>
              ? Uint8List.fromList(d)
              : null;
    } catch (_) {
      return null;
    }
  }

  /// PDF statistiques — POST /federis/exams/:id/reports/statistiques (blob).
  Future<Uint8List?> statsPdf(String examId, Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res = await _dio.post<List<int>>(
        '/federis/exams/$examId/reports/statistiques',
        data: body,
        options: Options(responseType: ResponseType.bytes),
      );
      final dynamic d = res.data;
      return d is Uint8List
          ? d
          : d is List<int>
              ? Uint8List.fromList(d)
              : null;
    } catch (_) {
      return null;
    }
  }

  /// PDF procès-verbal — POST /federis/exams/:id/reports/proces-verbal (blob).
  Future<Uint8List?> procVerbalPdf(String examId, Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res = await _dio.post<List<int>>(
        '/federis/exams/$examId/reports/proces-verbal',
        data: body,
        options: Options(responseType: ResponseType.bytes),
      );
      final dynamic d = res.data;
      return d is Uint8List
          ? d
          : d is List<int>
              ? Uint8List.fromList(d)
              : null;
    } catch (_) {
      return null;
    }
  }

  /// PDF d'une épreuve — GET /federis/patronat/epreuves/:id/pdf (blob).
  Future<Uint8List?> epreuvePdf(String epreuveId) async {
    try {
      final Response<dynamic> res = await _dio.get<List<int>>(
        '/federis/patronat/epreuves/$epreuveId/pdf',
        options: Options(responseType: ResponseType.bytes),
      );
      final dynamic d = res.data;
      return d is Uint8List
          ? d
          : d is List<int>
              ? Uint8List.fromList(d)
              : null;
    } catch (_) {
      return null;
    }
  }
}

// Petit utilitaire « let » pour rester lisible dans bureau().
extension _LetX<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
