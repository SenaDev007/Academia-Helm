// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Dossiers Élèves » — réplique 1:1 de StudentIdentityContent.tsx
// (web) + StudentDossierContent.tsx (dossier numérique 7 sections).
//
//  • Liste groupée niveau → classe → élève (GET /students paginé, limit 200)
//  • Filtres niveau / classe (GET /all-classes), recherche serveur `search`
//  • Détail « dossier numérique » : GET /students/:id/dossier (agrégat
//    backend), /students/:id/documents, /students/movement-history,
//    /students/id-cards/:id — mêmes endpoints que le web (BFF = proxy pur,
//    le mobile appelle le NestJS direct sans préfixe /api).
// Échec silencieux par appel (comme students_repository.dart).
// ═══════════════════════════════════════════════════════════════════════════


import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/academic_year_controller.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/format/name_format.dart';
import '../../../shared/utils/eval_labels.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'students_models.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Formatteurs & helpers de parsing tolérants (copie locale — les helpers
// privés de students_screen.dart / students_models.dart n'existent pas ici)
// ─────────────────────────────────────────────────────────────────────────────

/// ⭐ 2026-12-23 — noms complets des types d'évaluation (repli si le nom en
/// base est vide) — miroir kEvalNamesFr de parent_results_screen.dart et de
/// la lib evaluation-labels.ts du web.
const Map<String, String> kEvalNamesDossier = <String, String>{
  'EM1': 'Évaluation mensuelle 1',
  'EM2': 'Évaluation mensuelle 2',
  'EM3': 'Évaluation mensuelle 3',
  'EM4': 'Évaluation mensuelle 4',
  'EC': 'Évaluation certificative',
  'EP': 'Évaluation de passage',
  'INT1': 'Interrogation écrite 1',
  'INT2': 'Interrogation écrite 2',
  'IE1': 'Interrogation écrite 1',
  'IE2': 'Interrogation écrite 2',
  'DS1': 'Devoir surveillé 1',
  'DS2': 'Devoir surveillé 2',
  'FCA': 'First CA',
  'FIRST_CA': 'First CA',
  'SCA': 'Second CA',
  'SECOND_CA': 'Second CA',
  'EXAM': 'Examination',
  'EXAMINATION': 'Examination',
};
final DateFormat _kDate = DateFormat('dd/MM/yyyy');
final NumberFormat _kNum = NumberFormat.decimalPattern('fr');

String _fmtDate(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  return d == null ? '' : _kDate.format(d);
}

String _money(num? v) =>
    v == null ? '—' : '${_kNum.format(v)} FCFA';

int _i(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

double? _d(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');

String _avg2(dynamic v) {
  final double? x = _d(v);
  return x == null ? '—' : x.toStringAsFixed(2);
}

int? _ageOf(String? dob) {
  if (dob == null || dob.isEmpty) return null;
  final DateTime? d = DateTime.tryParse(dob);
  if (d == null) return null;
  final Duration diff = DateTime.now().difference(d);
  return (diff.inDays / 365.25).floor();
}

// ─────────────────────────────────────────────────────────────────────────────
// Badges — couleurs EXACTES du web (StudentIdentityContent / StudentDossier)
// ─────────────────────────────────────────────────────────────────────────────
const Map<String, ({String label, Color bg, Color fg, Color border})>
    _kStatus = <String, ({String label, Color bg, Color fg, Color border})>{
  'ACTIVE': (label: 'Inscrit', bg: Color(0xFFECFDF5), fg: Color(0xFF047857), border: Color(0xFFA7F3D0)),
  'PRE_REGISTERED': (label: 'Pré-inscrit', bg: Color(0xFFEFF6FF), fg: HelmPalette.navy700, border: Color(0xFFBFDBFE)),
  'ADMITTED': (label: 'Admis', bg: Color(0xFFFFFBEB), fg: Color(0xFFB45309), border: Color(0xFFFDE68A)),
  'ARCHIVED': (label: 'Archivé', bg: Color(0xFFF8FAFC), fg: Color(0xFF475569), border: Color(0xFFE2E8F0)),
  'WITHDRAWN': (label: 'Abandon', bg: Color(0xFFFFF1F2), fg: Color(0xFFBE123C), border: Color(0xFFFECDD3)),
  'EXCLUDED': (label: 'Exclu', bg: Color(0xFFFEF2F2), fg: Color(0xFFB91C1C), border: Color(0xFFFECACA)),
  'INACTIVE': (label: 'Inactif', bg: Color(0xFFF8FAFC), fg: Color(0xFF475569), border: Color(0xFFE2E8F0)),
  'PENDING': (label: 'En attente', bg: Color(0xFFEFF6FF), fg: HelmPalette.navy700, border: Color(0xFFBFDBFE)),
};

const Map<String, String> _kDocTypes = <String, String>{
  'BIRTH_CERTIFICATE': 'Acte de naissance',
  'NPI_CARD': 'Carte NPI',
  'SCHOOL_CERTIFICATE': 'Certificat de scolarité',
  'PHOTO': 'Photo d\u2019identité',
  'PREVIOUS_REPORT_CARD': 'Bulletin précédent',
  'MEDICAL_RECORD': 'Fiche médicale',
  'PARENTAL_AUTHORIZATION': 'Autorisation parentale',
  'TRANSFER_CERTIFICATE': 'Certificat de transfert',
  'OTHER': 'Autre document',
};

const Map<String, ({String label, Color color})> _kActions =
    <String, ({String label, Color color})>{
  'CHANGE_CLASS': (label: 'Changement de classe', color: HelmPalette.navy600),
  'WITHDRAW': (label: 'Abandon / Départ', color: Color(0xFFE11D48)),
  'EXCLUDE': (label: 'Exclusion administrative', color: Color(0xFFDC2626)),
  'EXIT': (label: 'Sortie fin d\u2019année', color: Color(0xFFD97706)),
  'REINTEGRATE': (label: 'Réintégration', color: Color(0xFF059669)),
  'TRANSFER': (label: 'Transfert', color: Color(0xFF4F46E5)),
  'ARCHIVE': (label: 'Archivage', color: Color(0xFF475569)),
  'PRE_REGISTER': (label: 'Pré-inscription', color: Color(0xFF0891B2)),
  'ADMIT': (label: 'Admission', color: Color(0xFF0D9488)),
  'RE_ENROLL': (label: 'Réinscription', color: Color(0xFF9333EA)),
  'PROMOTE': (label: 'Promotion', color: Color(0xFF16A34A)),
};

const Map<String, String> _kEnrollStatus = <String, String>{
  'ACTIVE': 'Inscrit', 'PENDING': 'En attente', 'ADMITTED': 'Admis',
  'PRE_REGISTERED': 'Pré-inscrit', 'COMPLETED': 'Terminé',
  'WITHDRAWN': 'Abandon', 'ARCHIVED': 'Archivé', 'TRANSFERRED': 'Transféré',
  'GRADUATED': 'Diplômé',
};

const Map<String, String> _kEnrollType = <String, String>{
  'NEW': 'Nouvel élève', 'REPEAT': 'Ancien élève (réinscription)',
};

const Map<String, ({String label, Color bg, Color fg})> _kRcStatus =
    <String, ({String label, Color bg, Color fg})>{
  'DRAFT': (label: 'Projet', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'PUBLISHED': (label: 'Publié', bg: Color(0xFFECFDF5), fg: Color(0xFF047857)),
  'VALIDATED': (label: 'Validé', bg: Color(0xFFECFDF5), fg: Color(0xFF047857)),
  'DIRECTOR_SIGNED': (label: 'Signé (direction)', bg: Color(0xFFEEF2FF), fg: Color(0xFF4338CA)),
  'TEACHER_DISTRIBUTED': (label: 'Distribué', bg: Color(0xFFEFF6FF), fg: HelmPalette.navy700),
  'TEACHER_SIGNED': (label: 'Signé (enseignant)', bg: Color(0xFFEEF2FF), fg: Color(0xFF4338CA)),
  'PARENT_SENT': (label: 'Envoyé aux parents', bg: Color(0xFFF0FDFA), fg: Color(0xFF0F766E)),
};

const Map<String, String> _kRegimes = <String, String>{
  'TEACHER_CHILD': 'Enfant enseignant', 'SCHOLARSHIP': 'Boursier',
  'SPECIAL': 'Spécial',
};

const Map<String, String> _kQuali = <String, String>{
  'TS': 'Très Satisfaisant', 'S': 'Satisfaisant',
  'PS': 'Peu Satisfaisant', 'NS': 'Non Satisfaisant',
};

const Map<String, Color> _kQualiBg = <String, Color>{
  'TS': Color(0xFFD1FAE5), 'S': Color(0xFFE0F2FE),
  'PS': Color(0xFFFEF3C7), 'NS': Color(0xFFFFE4E6),
};

const Map<String, Color> _kQualiFg = <String, Color>{
  'TS': Color(0xFF065F46), 'S': Color(0xFF075985),
  'PS': Color(0xFF92400E), 'NS': Color(0xFF9F1239),
};

const Map<String, int> _kLevelOrder = <String, int>{
  'MATERNELLE': 1, 'MAT': 1, 'PRIMAIRE': 2, 'PRIMARY': 2,
  'SECONDAIRE': 3, 'SECONDARY': 3,
};

// ─────────────────────────────────────────────────────────────────────────────
// Modèles — préfixés StudentsDossiers
// ─────────────────────────────────────────────────────────────────────────────
class StudentsDossiersPage {
  final List<StudentsDossiersStudent> data;
  final int total;
  final int totalPages;
  const StudentsDossiersPage({
    required this.data,
    required this.total,
    required this.totalPages,
  });

  factory StudentsDossiersPage.fromJson(Map<String, dynamic> json) {
    final List<dynamic> list = json['data'] as List<dynamic>? ?? const [];
    return StudentsDossiersPage(
      data: list
          .whereType<Map<String, dynamic>>()
          .map(StudentsDossiersStudent.fromJson)
          .toList(),
      total: _i(json['total'], list.length),
      totalPages: _i(json['totalPages'], 1),
    );
  }
}

class StudentsDossiersGuardianLink {
  final String id;
  final String relationship;
  final bool isPrimary;
  final String firstName;
  final String lastName;
  final String? phone;
  final String? email;
  final String? address;
  const StudentsDossiersGuardianLink({
    required this.id,
    required this.relationship,
    required this.isPrimary,
    required this.firstName,
    required this.lastName,
    this.phone,
    this.email,
    this.address,
  });

  String get fullName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);
  String get initials =>
      '${firstName.isNotEmpty ? firstName[0] : ''}${lastName.isNotEmpty ? lastName[0] : ''}'
          .toUpperCase();

  /// Tolérant : accepte la jonction {relationship, isPrimary, guardian{…}}
  /// ou un responsable « plat ».
  factory StudentsDossiersGuardianLink.fromAny(dynamic raw) {
    final Map<String, dynamic> j = raw is Map<String, dynamic>
        ? raw
        : const <String, dynamic>{};
    final Map<String, dynamic> g = j['guardian'] is Map<String, dynamic>
        ? j['guardian'] as Map<String, dynamic>
        : j;
    return StudentsDossiersGuardianLink(
      id: _s(j['id']) ?? _s(g['id']) ?? '',
      relationship: _s(j['relationship']) ?? 'Responsable',
      isPrimary: j['isPrimary'] == true,
      firstName: _s(g['firstName']) ?? '',
      lastName: _s(g['lastName']) ?? '',
      phone: _s(g['phone']),
      email: _s(g['email']),
      address: _s(g['address']),
    );
  }
}

class StudentsDossiersEnrollmentRow {
  final String id;
  final String status;
  final String? enrollmentType;
  final String? enrollmentDate;
  final String? classId;
  final String? className;
  final String? yearName;
  final String? levelName;
  const StudentsDossiersEnrollmentRow({
    required this.id,
    required this.status,
    this.enrollmentType,
    this.enrollmentDate,
    this.classId,
    this.className,
    this.yearName,
    this.levelName,
  });

  factory StudentsDossiersEnrollmentRow.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cls = json['academicClass'] is Map<String, dynamic>
        ? json['academicClass'] as Map<String, dynamic>
        : (json['class'] is Map<String, dynamic>
            ? json['class'] as Map<String, dynamic>
            : const <String, dynamic>{});
    final Map<String, dynamic> year = json['academicYear'] is Map<String, dynamic>
        ? json['academicYear'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> level = json['schoolLevel'] is Map<String, dynamic>
        ? json['schoolLevel'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return StudentsDossiersEnrollmentRow(
      id: _s(json['id']) ?? '',
      status: _s(json['status']) ?? '',
      enrollmentType: _s(json['enrollmentType']),
      enrollmentDate: _s(json['enrollmentDate']),
      classId: _s(cls['id']),
      className: _s(cls['name']),
      yearName: _s(year['name'] ?? year['label']),
      levelName: _s(level['name'] ?? level['label']),
    );
  }
}

class StudentsDossiersStudent {
  final String id;
  final String firstName;
  final String lastName;
  final String? matricule;
  final String? studentCode;
  final String? npi;
  final String? gender;
  final String? dateOfBirth;
  final String? placeOfBirth;
  final String? nationality;
  final String? address;
  final String? photoUrl;
  final String status;
  final String? regimeType;
  final List<StudentsDossiersGuardianLink> guardians;
  final List<StudentsDossiersEnrollmentRow> enrollments;

  const StudentsDossiersStudent({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.matricule,
    this.studentCode,
    this.npi,
    this.gender,
    this.dateOfBirth,
    this.placeOfBirth,
    this.nationality,
    this.address,
    this.photoUrl,
    required this.status,
    this.regimeType,
    this.guardians = const <StudentsDossiersGuardianLink>[],
    this.enrollments = const <StudentsDossiersEnrollmentRow>[],
  });

  /// Affichage web : « NOM Prénom » (standard national des noms).
  String get displayName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);
  String get fullName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);
  String get initials =>
      '${lastName.isNotEmpty ? lastName[0] : ''}${firstName.isNotEmpty ? firstName[0] : ''}'
          .toUpperCase();
  String get matriculeOrCode =>
      (matricule?.isNotEmpty ?? false) ? matricule! : (studentCode ?? '');
  String get genderLabel =>
      gender == 'M' ? 'Masculin' : (gender == 'F' ? 'Féminin' : '—');
  String get regimeLabel => _kRegimes[regimeType] ?? 'Normal';

  factory StudentsDossiersStudent.fromJson(Map<String, dynamic> json) {
    final List<dynamic> sg = json['studentGuardians'] as List<dynamic>? ?? const [];
    final List<dynamic> se = json['studentEnrollments'] as List<dynamic>? ?? const [];
    return StudentsDossiersStudent(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']) ?? '',
      lastName: _s(json['lastName']) ?? '',
      matricule: _s(json['matricule']),
      studentCode: _s(json['studentCode']),
      npi: _s(json['npi']),
      gender: _s(json['gender']),
      dateOfBirth: _s(json['dateOfBirth']),
      placeOfBirth: _s(json['placeOfBirth']),
      nationality: _s(json['nationality']),
      address: _s(json['address']),
      photoUrl: _s(json['photoUrl']),
      status: _s(json['status']) ?? 'ACTIVE',
      regimeType: _s(json['regimeType']),
      guardians: sg.map(StudentsDossiersGuardianLink.fromAny).toList(),
      enrollments: se
          .whereType<Map<String, dynamic>>()
          .map(StudentsDossiersEnrollmentRow.fromJson)
          .toList(),
    );
  }
}

// ── Détail du dossier (agrégat backend GET /students/:id/dossier) ──
class StudentsDossiersOriginAdmission {
  final String? admissionNumber;
  final String? applicationDate;
  final String? previousSchool;
  final String? previousLevel;
  final String? changeReason;
  const StudentsDossiersOriginAdmission({
    this.admissionNumber,
    this.applicationDate,
    this.previousSchool,
    this.previousLevel,
    this.changeReason,
  });

  factory StudentsDossiersOriginAdmission.fromJson(Map<String, dynamic> json) =>
      StudentsDossiersOriginAdmission(
        admissionNumber: _s(json['admissionNumber']),
        applicationDate: _s(json['applicationDate']),
        previousSchool: _s(json['previousSchool']),
        previousLevel: _s(json['previousLevel']),
        changeReason: _s(json['changeReason']),
      );
}

class StudentsDossiersRcItem {
  final String? subject;
  final double? average;
  final double? coefficient;
  final String? appreciation;
  final String? qualitativeCode;
  final String? rank;
  // ⭐ 2026-12-23 — rang matière CALCULÉ par l'API dans la classe de l'élève
  //  (computedRank) — les ReportCardItem.rank sont souvent NULL en base.
  final String? computedRank;
  const StudentsDossiersRcItem({
    this.subject,
    this.average,
    this.coefficient,
    this.appreciation,
    this.qualitativeCode,
    this.rank,
    this.computedRank,
  });

  factory StudentsDossiersRcItem.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> sub = json['subject'] is Map<String, dynamic>
        ? json['subject'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return StudentsDossiersRcItem(
      subject: _s(sub['name'] ?? json['subjectName']),
      average: _d(json['average']),
      coefficient: _d(json['coefficient'] ?? 1),
      appreciation: _s(json['appreciation'] ?? json['comments']),
      qualitativeCode: _s(json['qualitativeCode']),
      rank: _s(json['computedRank'] ?? json['rank']),
    );
  }
}

class StudentsDossiersReportCard {
  final String id;
  final String? periodName;
  final String? type;
  final String? status;
  final String yearName;
  final double? overallAverage;
  final String? rank;
  final bool isQualitative;
  final String? qualitativeOverall;
  final Map<String, int> qualitativeCounts;
  final String cycle; // MATERNELLE | PRIMAIRE | SECONDAIRE
  // ⭐ 2026-12-23 — type d'évaluation du bulletin (EM1, EC…) + bornes de
  //  session renvoyées par le dossier API : le libellé affiché est recalculé
  //  (mois de FIN) au lieu du « Trimestre 1 » figé sur chaque bulletin.
  final String? evaluationTypeName;
  final String? evaluationTypeCode;
  final String? evaluationStartDate;
  final String? evaluationEndDate;
  final List<StudentsDossiersRcItem> items;
  const StudentsDossiersReportCard({
    required this.id,
    this.periodName,
    this.type,
    this.status,
    this.yearName = 'Année inconnue',
    this.overallAverage,
    this.rank,
    required this.isQualitative,
    this.qualitativeOverall,
    required this.qualitativeCounts,
    required this.cycle,
    this.evaluationTypeName,
    this.evaluationTypeCode,
    this.evaluationStartDate,
    this.evaluationEndDate,
    this.items = const <StudentsDossiersRcItem>[],
  });

  /// ⭐ 2026-12-23 — libellé du bulletin : « Évaluation mensuelle 1 – mois
  /// d'octobre 2026 » (mois par DATE DE FIN — règle promoteur 2026-12-18,
  /// miroir du module Examen et du portail parent) ; repli : nom de période.
  /// Le mois figé éventuellement stocké dans evaluationTypeName est RETIRÉ
  /// (ancienne règle de calcul) avant recomposition.
  String get periodLabel {
    final String code = (evaluationTypeCode ?? '').toUpperCase().trim();
    String name = (evaluationTypeName ?? '').trim();
    if (name.isNotEmpty) {
      // Raw string DOUBLEMENT guillemetée (r'...' ne peut pas contenir \')
      // — miroir exact du web : /\s*[–—-]\s*mois\s+d[e\u2019']?\s*.*$/i
      name = name.replaceAll(
          RegExp(r"\s*[–—-]\s*mois\s+d[e\u2019']?\s*.*$", caseSensitive: false),
          '');
    }
    if (name.isEmpty && kEvalNamesDossier.containsKey(code)) {
      name = kEvalNamesDossier[code]!;
    }
    if (name.isEmpty) {
      return (periodName?.isNotEmpty ?? false)
          ? periodName!
          : (type ?? 'Période');
    }
    final DateTime? d = evalEffectiveDateOf(
      endDate: evaluationEndDate,
      evaluationDate: evaluationStartDate,
    );
    return d != null ? '$name – ${evalMonthLabelOf(d)}' : name;
  }

  factory StudentsDossiersReportCard.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level = json['schoolLevel'] is Map<String, dynamic>
        ? json['schoolLevel'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> year = json['academicYear'] is Map<String, dynamic>
        ? json['academicYear'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final String cycle;
    if (json['isQualitative'] == true) {
      cycle = 'MATERNELLE';
    } else if (((_s(level['code'] ?? json['cycleCode']) ?? '').toUpperCase()) ==
        'SECONDAIRE') {
      cycle = 'SECONDAIRE';
    } else {
      cycle = 'PRIMAIRE';
    }
    final Map<String, dynamic> counts = json['qualitativeCounts'] is Map<String, dynamic>
        ? json['qualitativeCounts'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return StudentsDossiersReportCard(
      id: _s(json['id']) ?? '',
      periodName: _s(json['periodName']),
      type: _s(json['type']),
      status: _s(json['status']),
      yearName: _s(year['name'] ?? year['label']) ?? 'Année inconnue',
      overallAverage: _d(json['overallAverage']),
      rank: _s(json['rank']),
      isQualitative: json['isQualitative'] == true,
      qualitativeOverall: _s(json['qualitativeOverall']),
      evaluationTypeName: _s(json['evaluationTypeName']),
      evaluationTypeCode: _s(json['evaluationTypeCode']),
      evaluationStartDate: _s(json['evaluationStartDate']),
      evaluationEndDate: _s(json['evaluationEndDate']),
      qualitativeCounts: counts
          .map((String k, dynamic v) => MapEntry<String, int>(k, _i(v))),
      cycle: cycle,
      items: (json['items'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(StudentsDossiersRcItem.fromJson)
          .toList(),
    );
  }
}

class StudentsDossiersAcademicRecord {
  final String? yearName;
  final String? className;
  final double? averageScore;
  final String? rank;
  final int totalAbsences;
  final int totalIncidents;
  final bool isMaternelle;
  const StudentsDossiersAcademicRecord({
    this.yearName,
    this.className,
    this.averageScore,
    this.rank,
    required this.totalAbsences,
    required this.totalIncidents,
    required this.isMaternelle,
  });

  factory StudentsDossiersAcademicRecord.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> year = json['academicYear'] is Map<String, dynamic>
        ? json['academicYear'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> cls = json['class'] is Map<String, dynamic>
        ? json['class'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> level = json['schoolLevel'] is Map<String, dynamic>
        ? json['schoolLevel'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return StudentsDossiersAcademicRecord(
      yearName: _s(year['name'] ?? year['label']),
      className: _s(cls['name'] ?? level['name']),
      averageScore: _d(json['averageScore']),
      rank: _s(json['rank']),
      totalAbsences: _i(json['totalAbsences']),
      totalIncidents: _i(json['totalIncidents']),
      isMaternelle: (_s(level['code']) ?? '').toUpperCase() == 'MATERNELLE',
    );
  }
}

class StudentsDossiersDiscipline {
  final String? yearName;
  final int absencesCount;
  final int unjustifiedAbsences;
  final int incidentsCount;
  final int sanctionsCount;
  const StudentsDossiersDiscipline({
    this.yearName,
    required this.absencesCount,
    required this.unjustifiedAbsences,
    required this.incidentsCount,
    required this.sanctionsCount,
  });

  factory StudentsDossiersDiscipline.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> year = json['academicYear'] is Map<String, dynamic>
        ? json['academicYear'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return StudentsDossiersDiscipline(
      yearName: _s(year['name'] ?? year['label']),
      absencesCount: _i(json['absencesCount']),
      unjustifiedAbsences: _i(json['unjustifiedAbsences']),
      incidentsCount: _i(json['incidentsCount']),
      sanctionsCount: _i(json['sanctionsCount']),
    );
  }
}

class StudentsDossiersAbsence {
  final String? date;
  final String? absenceType;
  final bool isJustified;
  const StudentsDossiersAbsence({this.date, this.absenceType, required this.isJustified});

  factory StudentsDossiersAbsence.fromJson(Map<String, dynamic> json) =>
      StudentsDossiersAbsence(
        date: _s(json['date']),
        absenceType: _s(json['absenceType'] ?? json['type']) ?? 'Absence',
        isJustified: json['isJustified'] == true,
      );
}

class StudentsDossiersIncident {
  final String? actionDate;
  final String? actionType;
  final String? reason;
  const StudentsDossiersIncident({this.actionDate, this.actionType, this.reason});

  factory StudentsDossiersIncident.fromJson(Map<String, dynamic> json) =>
      StudentsDossiersIncident(
        actionDate: _s(json['actionDate']),
        actionType: _s(json['actionType']) ?? 'Incident',
        reason: _s(json['reason']),
      );
}

class StudentsDossiersDocument {
  final String id;
  final String documentType;
  final String? fileName;
  final String? createdAt;
  const StudentsDossiersDocument({
    required this.id,
    required this.documentType,
    this.fileName,
    this.createdAt,
  });

  String get typeLabel => _kDocTypes[documentType] ?? documentType;

  factory StudentsDossiersDocument.fromJson(Map<String, dynamic> json) =>
      StudentsDossiersDocument(
        id: _s(json['id']) ?? '',
        documentType: _s(json['documentType']) ?? 'OTHER',
        fileName: _s(json['fileName']),
        createdAt: _s(json['createdAt']),
      );
}

class StudentsDossiersFinanceBreakdown {
  final String id;
  final String? name;
  final double standardAmount;
  final double appliedAmount;
  final double reduction;
  final double paidAmount;
  final double remainingAmount;
  const StudentsDossiersFinanceBreakdown({
    required this.id,
    this.name,
    required this.standardAmount,
    required this.appliedAmount,
    required this.reduction,
    required this.paidAmount,
    required this.remainingAmount,
  });

  factory StudentsDossiersFinanceBreakdown.fromJson(Map<String, dynamic> json) =>
      StudentsDossiersFinanceBreakdown(
        id: _s(json['id']) ?? '',
        name: _s(json['name']),
        standardAmount: _d(json['standardAmount']) ?? 0,
        appliedAmount: _d(json['appliedAmount']) ?? 0,
        reduction: _d(json['reduction']) ?? 0,
        paidAmount: _d(json['paidAmount']) ?? 0,
        remainingAmount: _d(json['remainingAmount']) ?? 0,
      );
}

class StudentsDossiersFinanceTx {
  final String id;
  final String? type;
  final double amount;
  final String? paymentMethod;
  final String? reference;
  final String? createdAt;
  const StudentsDossiersFinanceTx({
    required this.id,
    this.type,
    required this.amount,
    this.paymentMethod,
    this.reference,
    this.createdAt,
  });

  factory StudentsDossiersFinanceTx.fromJson(Map<String, dynamic> json) =>
      StudentsDossiersFinanceTx(
        id: _s(json['id']) ?? '',
        type: _s(json['type']),
        amount: _d(json['amount']) ?? 0,
        paymentMethod: _s(json['paymentMethod']),
        reference: _s(json['reference']),
        createdAt: _s(json['createdAt']),
      );
}

class StudentsDossiersFinanceYear {
  final String academicYearId;
  final String yearName;
  final String? regimeLabel;
  final String? accountStatus;
  final double standardTotal;
  final double netDue;
  final double reductionTotal;
  final double reductionPercent;
  final bool hasReduction;
  final double totalDue;
  final double totalPaid;
  final double balance;
  final double arrearsAmount;
  final double carriedArrears;
  final double inscriptionStandard;
  final double reinscriptionStandard;
  final double tuitionStandard;
  final double otherStandard;
  final List<StudentsDossiersFinanceBreakdown> breakdowns;
  final List<StudentsDossiersFinanceTx> transactions;
  const StudentsDossiersFinanceYear({
    required this.academicYearId,
    required this.yearName,
    this.regimeLabel,
    this.accountStatus,
    required this.standardTotal,
    required this.netDue,
    required this.reductionTotal,
    required this.reductionPercent,
    required this.hasReduction,
    required this.totalDue,
    required this.totalPaid,
    required this.balance,
    required this.arrearsAmount,
    required this.carriedArrears,
    required this.inscriptionStandard,
    required this.reinscriptionStandard,
    required this.tuitionStandard,
    required this.otherStandard,
    this.breakdowns = const <StudentsDossiersFinanceBreakdown>[],
    this.transactions = const <StudentsDossiersFinanceTx>[],
  });

  factory StudentsDossiersFinanceYear.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> year = json['academicYear'] is Map<String, dynamic>
        ? json['academicYear'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> account = json['account'] is Map<String, dynamic>
        ? json['account'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> regime = json['regime'] is Map<String, dynamic>
        ? json['regime'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> feeTotals = json['feeTotals'] is Map<String, dynamic>
        ? json['feeTotals'] as Map<String, dynamic>
        : const <String, dynamic>{};
    double feeStd(String key) {
      final dynamic node = feeTotals[key];
      if (node is Map<String, dynamic>) return _d(node['standard']) ?? 0;
      return 0;
    }
    return StudentsDossiersFinanceYear(
      academicYearId: _s(json['academicYearId']) ?? '',
      yearName: _s(year['name'] ?? year['label']) ?? 'Année inconnue',
      regimeLabel: regime.isEmpty ? null : _s(regime['label'] ?? regime['code']),
      accountStatus: _s(account['status']),
      standardTotal: _d(json['standardTotal']) ?? 0,
      netDue: _d(json['netDue']) ?? 0,
      reductionTotal: _d(json['reductionTotal']) ?? 0,
      reductionPercent: _d(json['reductionPercent']) ?? 0,
      hasReduction: json['hasReduction'] == true,
      totalDue: _d(account['totalDue']) ?? 0,
      totalPaid: _d(account['totalPaid']) ?? 0,
      balance: _d(account['balance']) ?? 0,
      arrearsAmount: _d(account['arrearsAmount']) ?? 0,
      carriedArrears: _d(account['carriedArrears']) ?? 0,
      inscriptionStandard: feeStd('inscription'),
      reinscriptionStandard: feeStd('reinscription'),
      tuitionStandard: feeStd('tuition'),
      otherStandard: feeStd('other'),
      breakdowns: (json['breakdowns'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(StudentsDossiersFinanceBreakdown.fromJson)
          .toList(),
      transactions: (json['transactions'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(StudentsDossiersFinanceTx.fromJson)
          .toList(),
    );
  }
}

class StudentsDossiersFinanceGlobal {
  final int yearsCount;
  final double standardTotal;
  final double netDue;
  final double reductionTotal;
  final double reductionPercent;
  final bool hasReduction;
  final double totalDue;
  final double totalPaid;
  final double balance;
  final double arrears;
  const StudentsDossiersFinanceGlobal({
    required this.yearsCount,
    required this.standardTotal,
    required this.netDue,
    required this.reductionTotal,
    required this.reductionPercent,
    required this.hasReduction,
    required this.totalDue,
    required this.totalPaid,
    required this.balance,
    required this.arrears,
  });

  factory StudentsDossiersFinanceGlobal.fromJson(Map<String, dynamic> json) =>
      StudentsDossiersFinanceGlobal(
        yearsCount: _i(json['yearsCount']),
        standardTotal: _d(json['standardTotal']) ?? 0,
        netDue: _d(json['netDue']) ?? 0,
        reductionTotal: _d(json['reductionTotal']) ?? 0,
        reductionPercent: _d(json['reductionPercent']) ?? 0,
        hasReduction: json['hasReduction'] == true,
        totalDue: _d(json['totalDue']) ?? 0,
        totalPaid: _d(json['totalPaid']) ?? 0,
        balance: _d(json['balance']) ?? 0,
        arrears: _d(json['arrears']) ?? 0,
      );
}

class StudentsDossiersDossier {
  final List<StudentsDossiersGuardianLink> guardians;
  final List<StudentsDossiersEnrollmentRow> enrollments;
  final StudentsDossiersOriginAdmission? originatingAdmission;
  final List<StudentsDossiersReportCard> reportCards;
  final List<StudentsDossiersAcademicRecord> academicRecords;
  final List<StudentsDossiersDiscipline> disciplinarySummaries;
  final List<StudentsDossiersAbsence> recentAbsences;
  final List<StudentsDossiersIncident> recentIncidents;
  final List<StudentsDossiersDocument> documents;
  final List<StudentsDossiersFinanceYear> financeByYear;
  final StudentsDossiersFinanceGlobal? financeGlobal;
  // ⭐ 2026-12-16 — FIX « dossier numérique : naissance / nationalité / NPI
  //    non récupérés » (retour direction) : l'agrégat backend renvoie une
  //    section `identity` COMPLÈTE (dateOfBirth, placeOfBirth, nationality,
  //    npi, régime, adresse…) — elle était ENTIÈREMENT IGNORÉE par le parsing
  //    mobile → la fiche identité affichait les champs de la LISTE (souvent
  //    absents, notamment depuis le portail parent). Elle est désormais
  //    parsée et fusionnée dans l'élève affiché (voir _effectiveStudent).
  final StudentsDossiersStudent? identity;
  const StudentsDossiersDossier({
    this.guardians = const <StudentsDossiersGuardianLink>[],
    this.enrollments = const <StudentsDossiersEnrollmentRow>[],
    this.originatingAdmission,
    this.reportCards = const <StudentsDossiersReportCard>[],
    this.academicRecords = const <StudentsDossiersAcademicRecord>[],
    this.disciplinarySummaries = const <StudentsDossiersDiscipline>[],
    this.recentAbsences = const <StudentsDossiersAbsence>[],
    this.recentIncidents = const <StudentsDossiersIncident>[],
    this.documents = const <StudentsDossiersDocument>[],
    this.financeByYear = const <StudentsDossiersFinanceYear>[],
    this.financeGlobal,
    this.identity,
  });

  factory StudentsDossiersDossier.fromJson(Map<String, dynamic> json) {
    List<Map<String, dynamic>> maps(String key) =>
        (json[key] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();
    final dynamic origin = json['originatingAdmission'];
    final dynamic global = json['financeGlobal'];
    return StudentsDossiersDossier(
      guardians: maps('guardians').map(StudentsDossiersGuardianLink.fromAny).toList(),
      enrollments: maps('studentEnrollments')
          .map(StudentsDossiersEnrollmentRow.fromJson)
          .toList(),
      originatingAdmission: origin is Map<String, dynamic>
          ? StudentsDossiersOriginAdmission.fromJson(origin)
          : null,
      reportCards: maps('reportCards').map(StudentsDossiersReportCard.fromJson).toList(),
      academicRecords: maps('academicRecords')
          .map(StudentsDossiersAcademicRecord.fromJson)
          .toList(),
      disciplinarySummaries: maps('disciplinarySummaries')
          .map(StudentsDossiersDiscipline.fromJson)
          .toList(),
      recentAbsences: maps('recentAbsences').map(StudentsDossiersAbsence.fromJson).toList(),
      recentIncidents: maps('recentDisciplinaryActions')
          .map(StudentsDossiersIncident.fromJson)
          .toList(),
      documents: maps('documents').map(StudentsDossiersDocument.fromJson).toList(),
      financeByYear: maps('financeByYear')
          .map(StudentsDossiersFinanceYear.fromJson)
          .toList(),
      financeGlobal:
          global is Map<String, dynamic> ? StudentsDossiersFinanceGlobal.fromJson(global) : null,
      identity: json['identity'] is Map<String, dynamic>
          ? StudentsDossiersStudent.fromJson(json['identity'] as Map<String, dynamic>)
          : null,
    );
  }
}

class StudentsDossiersMovement {
  final String id;
  final String action;
  final String? date;
  const StudentsDossiersMovement({required this.id, required this.action, this.date});

  factory StudentsDossiersMovement.fromJson(Map<String, dynamic> json) =>
      StudentsDossiersMovement(
        id: _s(json['id']) ?? '',
        action: _s(json['action']) ?? '',
        date: _s(json['date'] ?? json['createdAt']),
      );
}

class StudentsDossiersIdCard {
  final String id;
  final String? cardNumber;
  final String? generatedAt;
  final String? validUntil;
  const StudentsDossiersIdCard({
    required this.id,
    this.cardNumber,
    this.generatedAt,
    this.validUntil,
  });

  factory StudentsDossiersIdCard.fromJson(Map<String, dynamic> json) =>
      StudentsDossiersIdCard(
        id: _s(json['id']) ?? '',
        cardNumber: _s(json['cardNumber']),
        generatedAt: _s(json['generatedAt']),
        validUntil: _s(json['validUntil']),
      );
}

// ── Groupement visuel niveau → classe (comme le web) ──
class StudentsDossiersClassGroup {
  final String className;
  final List<StudentsDossiersStudent> students;
  const StudentsDossiersClassGroup({required this.className, required this.students});
}

class StudentsDossiersLevelGroup {
  final String levelName;
  final List<StudentsDossiersClassGroup> classes;
  const StudentsDossiersLevelGroup({required this.levelName, required this.classes});
}

// ─────────────────────────────────────────────────────────────────────────────
// Repository privé — pattern _getRaw/_get/_clean (échec silencieux par appel)
// ─────────────────────────────────────────────────────────────────────────────
class StudentsDossiersRepository {
  StudentsDossiersRepository(this._dio);

  final Dio _dio;

  /// GET /students — page paginée {data,total,totalPages} (limit 200 web).
  Future<StudentsDossiersPage?> students({
    required String academicYearId,
    int page = 1,
    int limit = 200,
    String? schoolLevelId,
    String? classId,
    String? search,
  }) async {
    final Map<String, dynamic>? data = await _get(
      '/students',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'page': '$page',
        'limit': '$limit',
        'schoolLevelId': schoolLevelId,
        'classId': classId,
        'search': search,
      },
    );
    return data == null ? null : StudentsDossiersPage.fromJson(data);
  }

  /// GET /classes paginé — arbre niveau → classes (filtres) ; miroir du BFF
  /// web /api/all-classes (route inexistante dans NestJS).
  Future<List<ClassOption>?> allClasses(String academicYearId) async {
    final List<dynamic> list = <dynamic>[];
    final Set<String> seen = <String>{};
    for (int page = 1; page <= 20; page++) {
      final dynamic data = await _getRaw(
        '/classes',
        query: <String, dynamic>{
          'academicYearId': academicYearId,
          'limit': '100',
          'page': '$page',
        },
      );
      final List<dynamic> part = data is List
          ? data
          : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
      for (final dynamic c in part) {
        final String cid = c is Map ? (c['id']?.toString() ?? '') : '';
        if (cid.isNotEmpty && seen.add(cid)) list.add(c);
      }
      if (part.length < 100) break;
    }
    return list
        .whereType<Map<String, dynamic>>()
        .map(ClassOption.fromJson)
        .where((ClassOption c) => c.id.isNotEmpty)
        .toList();
  }

  /// GET /students/:id/dossier — agrégat backend (7 sections).
  Future<StudentsDossiersDossier?> dossier(String studentId) async {
    final Map<String, dynamic>? data = await _get('/students/$studentId/dossier');
    return data == null ? null : StudentsDossiersDossier.fromJson(data);
  }

  /// GET /students/:id/documents
  Future<List<StudentsDossiersDocument>?> documents(String studentId) async {
    final dynamic data = await _getRaw('/students/$studentId/documents');
    final List<dynamic> list = data is List
        ? data
        : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(StudentsDossiersDocument.fromJson)
        .toList();
  }

  /// GET /students/movement-history?studentId=…&limit=50
  Future<List<StudentsDossiersMovement>?> movementHistory(String studentId) async {
    final dynamic data = await _getRaw(
      '/students/movement-history',
      query: <String, dynamic>{'studentId': studentId, 'limit': '50'},
    );
    final List<dynamic> list = data is List
        ? data
        : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(StudentsDossiersMovement.fromJson)
        .toList();
  }

  /// GET /students/id-cards/:studentId?academicYearId=…
  Future<StudentsDossiersIdCard?> idCard(String studentId, String? academicYearId) async {
    final Map<String, dynamic>? data = await _get(
      '/students/id-cards/$studentId',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return data == null ? null : StudentsDossiersIdCard.fromJson(data);
  }

  /// Année académique active de secours (GET /academic-years/current).
  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node = data['year'] is Map<String, dynamic>
        ? data['year'] as Map<String, dynamic>
        : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  // ── Bas niveau ────────────────────────────────────────────────────────────
  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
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

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}

final Provider<StudentsDossiersRepository> studentsDossiersRepositoryProvider =
    Provider<StudentsDossiersRepository>((Ref ref) {
  return StudentsDossiersRepository(ref.watch(apiClientProvider).dio);
});

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Dossiers Élèves »
// ═══════════════════════════════════════════════════════════════════════════
class StudentsDossiersTab extends ConsumerStatefulWidget {
  const StudentsDossiersTab({super.key});

  @override
  ConsumerState<StudentsDossiersTab> createState() => _StudentsDossiersTabState();
}

class _StudentsDossiersTabState extends ConsumerState<StudentsDossiersTab> {
  static const int _pageSize = 200;

  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;

  bool _loading = true;
  bool _loadingMore = false;
  bool _yearMissing = false;
  List<StudentsDossiersStudent>? _students; // null = échec de chargement
  List<ClassOption> _classes = const <ClassOption>[];
  int _total = 0;
  int _totalPages = 1;
  int _page = 1;
  String _searchSent = '';
  String _filterLevelId = '';
  String _filterClassId = '';
  int _npiCount = 0;

  StudentsDossiersStudent? _selected;
  int _selectedIndex = -1;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<String?> _yearId() async {
    // ⭐ 2026-12-12 (retour promoteur — dossier élève ≈ 30 s) — miroir du
    //    contrôleur du module : CONTEXTE GLOBAL d'année scolaire d'abord
    //    (résolu au login, header x-academic-year-id), puis l'année du
    //    tenant, puis GET /academic-years/current en secours. Avant, on
    //    sautait directement au secours réseau lent à chaque chargement.
    final AcademicYearState ys =
        await ref.read(academicYearProvider.notifier).ensureResolved();
    if (ys.yearId != null && ys.yearId!.isNotEmpty) return ys.yearId;
    final String? enriched =
        ref.read(authControllerProvider).tenant?.academicYearId;
    if (enriched != null && enriched.isNotEmpty) return enriched;
    return ref.read(studentsDossiersRepositoryProvider).activeYearId();
  }

  Future<void> _bootstrap() async {
    setState(() => _loading = true);
    final String? yearId = await _yearId();
    if (!mounted) return;
    if (yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _yearMissing = true;
      });
      return;
    }
    await _load(yearId);
  }

  Future<void> _load(String yearId) async {
    setState(() {
      _loading = true;
      _yearMissing = false;
    });
    final StudentsDossiersRepository repo = ref.read(studentsDossiersRepositoryProvider);
    // ⭐ 2026-12-12 (retour promoteur) — liste élèves + arbre classes EN
    //    PARALLÈLE (avant : deux vagues séquentielles, l'arbre /classes
    //    paginé s'ajoutait après la liste déjà lente).
    final List<dynamic> res = await Future.wait(<Future<dynamic>>[
      repo.students(
        academicYearId: yearId,
        page: 1,
        limit: _pageSize,
        schoolLevelId: _filterLevelId.isEmpty ? null : _filterLevelId,
        classId: _filterClassId.isEmpty ? null : _filterClassId,
        search: _searchSent.isEmpty ? null : _searchSent,
      ),
      repo.allClasses(yearId),
    ]);
    final StudentsDossiersPage? page = res[0] as StudentsDossiersPage?;
    final List<ClassOption>? classes = res[1] as List<ClassOption>?;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _page = 1;
      _students = page?.data;
      _total = page?.total ?? 0;
      _totalPages = page?.totalPages ?? 1;
      _classes = classes ?? const <ClassOption>[];
      _npiCount =
          (_students ?? const <StudentsDossiersStudent>[]).where((StudentsDossiersStudent s) => (s.npi ?? '').isNotEmpty).length;
    });
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _page >= _totalPages) return;
    final String? yearId = await _yearId();
    if (yearId == null || !mounted) return;
    setState(() => _loadingMore = true);
    final StudentsDossiersPage? page = await ref.read(studentsDossiersRepositoryProvider).students(
          academicYearId: yearId,
          page: _page + 1,
          limit: _pageSize,
          schoolLevelId: _filterLevelId.isEmpty ? null : _filterLevelId,
          classId: _filterClassId.isEmpty ? null : _filterClassId,
          search: _searchSent.isEmpty ? null : _searchSent,
        );
    if (!mounted) return;
    setState(() {
      _loadingMore = false;
      if (page != null) {
        final List<String> known =
            (_students ?? const <StudentsDossiersStudent>[]).map((StudentsDossiersStudent s) => s.id).toList();
        _students = <StudentsDossiersStudent>[
          ...?_students,
          ...page.data.where((StudentsDossiersStudent s) => !known.contains(s.id)),
        ];
        _page += 1;
        _total = page.total;
        _totalPages = page.totalPages;
        _npiCount = (_students ?? const <StudentsDossiersStudent>[])
            .where((StudentsDossiersStudent s) => (s.npi ?? '').isNotEmpty)
            .length;
      }
    });
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final String q = value.trim();
      if (q == _searchSent) return;
      _searchSent = q;
      final String? yearId = await _yearId();
      if (yearId != null && mounted) await _load(yearId);
    });
  }

  Future<void> _setLevelFilter(String levelId) async {
    setState(() {
      _filterLevelId = levelId;
      _filterClassId = '';
    });
    final String? yearId = await _yearId();
    if (yearId != null && mounted) await _load(yearId);
  }

  Future<void> _setClassFilter(String classId) async {
    setState(() => _filterClassId = classId);
    final String? yearId = await _yearId();
    if (yearId != null && mounted) await _load(yearId);
  }

  Future<void> _resetFilters() async {
    setState(() {
      _filterLevelId = '';
      _filterClassId = '';
      _searchCtrl.clear();
      _searchSent = '';
    });
    final String? yearId = await _yearId();
    if (yearId != null && mounted) await _load(yearId);
  }

  void _openStudent(int index) {
    final List<StudentsDossiersStudent> list = _students ?? const <StudentsDossiersStudent>[];
    if (index < 0 || index >= list.length) return;
    setState(() {
      _selected = list[index];
      _selectedIndex = index;
    });
  }

  void _navigate(int newIndex) {
    final List<StudentsDossiersStudent> list = _students ?? const <StudentsDossiersStudent>[];
    if (newIndex < 0 || newIndex >= list.length) return;
    setState(() {
      _selectedIndex = newIndex;
      _selected = list[newIndex];
    });
  }

  // ── Groupement niveau → classe (même logique que le web) ──
  List<StudentsDossiersLevelGroup> _groups() {
    final List<StudentsDossiersStudent> list =
        _students ?? const <StudentsDossiersStudent>[];
    final Map<String, ClassOption> levelById = <String, ClassOption>{};
    for (final ClassOption c in _classes) {
      if (c.levelId != null && c.levelId!.isNotEmpty && !levelById.containsKey(c.levelId)) {
        levelById[c.levelId!] = c;
      }
    }
    final Map<String, Map<String, StudentsDossiersClassGroup>> groups =
        <String, Map<String, StudentsDossiersClassGroup>>{};
    final Map<String, ClassOption> classById = <String, ClassOption>{};
    for (final ClassOption c in _classes) {
      classById[c.id] = c;
    }
    for (final StudentsDossiersStudent s in list) {
      final StudentsDossiersEnrollmentRow enr = s.enrollments
          .firstWhere(
            (StudentsDossiersEnrollmentRow e) => (e.classId ?? '').isNotEmpty,
            orElse: () => const StudentsDossiersEnrollmentRow(id: '', status: ''),
          );
      final String classId = (enr.classId ?? '').isNotEmpty ? enr.classId! : 'none';
      final String className =
          (enr.className ?? '').isNotEmpty ? enr.className! : 'Non affecté';
      final String levelId = (enr.classId ?? '').isNotEmpty
          ? (classById[enr.classId]?.levelId ?? '')
          : '';
      final String levelName = levelId.isNotEmpty
          ? (levelById[levelId]?.levelLabel ?? 'Autre')
          : 'Non affecté';
      final Map<String, StudentsDossiersClassGroup> classes =
          groups.putIfAbsent(levelName, () => <String, StudentsDossiersClassGroup>{});
      final StudentsDossiersClassGroup cg = classes.putIfAbsent(
        classId,
        () => StudentsDossiersClassGroup(className: className, students: <StudentsDossiersStudent>[]),
      );
      cg.students.add(s);
    }
    return groups.entries
        .map((MapEntry<String, Map<String, StudentsDossiersClassGroup>> e) =>
            StudentsDossiersLevelGroup(
              levelName: e.key,
              classes: e.value.values.toList()
                ..sort((StudentsDossiersClassGroup a, StudentsDossiersClassGroup b) =>
                    a.className.toLowerCase().compareTo(b.className.toLowerCase())),
            ))
        .toList();
  }

  List<({String id, String label})> _levels() {
    final Map<String, ClassOption> byId = <String, ClassOption>{};
    for (final ClassOption c in _classes) {
      if (c.levelId != null && c.levelId!.isNotEmpty && !byId.containsKey(c.levelId)) {
        byId[c.levelId!] = c;
      }
    }
    final List<MapEntry<String, ClassOption>> entries = byId.entries.toList()
      ..sort((MapEntry<String, ClassOption> a, MapEntry<String, ClassOption> b) {
        final int oa = _kLevelOrder[(a.value.levelCode ?? '').toUpperCase()] ?? 99;
        final int ob = _kLevelOrder[(b.value.levelCode ?? '').toUpperCase()] ?? 99;
        if (oa != ob) return oa - ob;
        return (a.value.levelLabel ?? '').compareTo(b.value.levelLabel ?? '');
      });
    return entries
        .map((MapEntry<String, ClassOption> e) =>
            (id: e.key, label: e.value.levelLabel ?? 'Niveau'))
        .toList();
  }

  List<ClassOption> _classesOfLevel() {
    final List<ClassOption> list = _filterLevelId.isEmpty
        ? _classes
        : _classes.where((ClassOption c) => c.levelId == _filterLevelId).toList()
      ..sort((ClassOption a, ClassOption b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  @override
  Widget build(BuildContext context) {
    if (_selected != null) {
      return StudentsDossiersDetailView(
        key: ValueKey<String>(_selected!.id),
        student: _selected!,
        position: _selectedIndex + 1,
        total: (_students ?? const <StudentsDossiersStudent>[]).length,
        onBack: () => setState(() => _selected = null),
        onNavigate: _navigate,
      );
    }

    final bool hasFilters =
        _filterLevelId.isNotEmpty || _filterClassId.isNotEmpty || _searchSent.isNotEmpty;

    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _bootstrap,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── En-tête « Dossiers Élèves » (comme le web) ──
          FadeSlideIn(
            child: HelmCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.shield_outlined,
                            size: 20, color: HelmPalette.navy600),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'Dossiers Élèves',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${(_students ?? const <StudentsDossiersStudent>[]).length} élève(s) affiché(s) sur $_total · $_npiCount avec NPI',
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: HelmPalette.graphite500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _searchCtrl,
                    onChanged: _onSearchChanged,
                    decoration: InputDecoration(
                      hintText: 'Rechercher...',
                      prefixIcon: const Icon(Icons.search,
                          size: 18, color: Color(0xFF94A3B8)),
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      isDense: true,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: HelmPalette.navySite),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // ── Filtres niveau / classe + réinitialisation ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 60),
            child: Column(
              children: <Widget>[
                _chipRow(
                  <_ChipItem>[
                    const _ChipItem(id: '', label: 'Tous les niveaux'),
                    ..._levels().map((({String id, String label}) l) =>
                        _ChipItem(id: l.id, label: l.label)),
                  ],
                  _filterLevelId,
                  _setLevelFilter,
                ),
                const SizedBox(height: 8),
                _chipRow(
                  <_ChipItem>[
                    const _ChipItem(id: '', label: 'Toutes les classes'),
                    ..._classesOfLevel().map((ClassOption c) =>
                        _ChipItem(id: c.id, label: c.name)),
                  ],
                  _filterClassId,
                  _setClassFilter,
                ),
                if (hasFilters)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _resetFilters,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 30),
                      ),
                      child: const Text(
                        '✕ Réinitialiser',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 2),

          // ── Contenu ──
          if (_loading)
            for (int i = 0; i < 5; i++)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: ShimmerBox(width: double.infinity, height: 110, radius: 14),
              )
          else if (_yearMissing)
            ErrorPanel(
              message: 'Année académique introuvable — impossible de charger les dossiers élèves.',
              onRetry: _bootstrap,
            )
          else if (_students == null)
            ErrorPanel(
              message: 'Impossible de charger les dossiers élèves. Vérifiez la connexion puis réessayez.',
              onRetry: _bootstrap,
            )
          else if (_students!.isEmpty)
            const FadeSlideIn(
              child: HelmCard(
                child: Column(
                  children: <Widget>[
                    Icon(Icons.person_off_outlined,
                        size: 40, color: Color(0xFFCBD5E1)),
                    SizedBox(height: 8),
                    Text(
                      'Aucun élève trouvé',
                      style: TextStyle(fontSize: 13, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
            )
          else ...<Widget>[
            ..._buildGroups(),
            // ── Rappel pagination + « Charger plus » ──
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Center(
                child: Text(
                  'Affichage ${(_students ?? const <StudentsDossiersStudent>[]).length} sur $_total élève(s)',
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: HelmPalette.graphite500,
                  ),
                ),
              ),
            ),
            if (_page < _totalPages)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Center(
                  child: OutlinedButton.icon(
                    onPressed: _loadingMore ? null : _loadMore,
                    icon: _loadingMore
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add, size: 16),
                    label: Text(
                      _loadingMore
                          ? 'Chargement...'
                          : 'Charger plus (${_total - (_students ?? const <StudentsDossiersStudent>[]).length} restants)',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.navy700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFFBFDBFE)),
                      backgroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildGroups() {
    final List<StudentsDossiersLevelGroup> groups = _groups();
    final List<Widget> out = <Widget>[];
    for (int gi = 0; gi < groups.length; gi++) {
      final StudentsDossiersLevelGroup group = groups[gi];
      final int count = group.classes.fold<int>(
          0, (int a, StudentsDossiersClassGroup c) => a + c.students.length);
      out.add(FadeSlideIn(
        delay: Duration(milliseconds: 60 * (gi < 8 ? gi : 8)),
        child: Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 8),
          child: Row(
            children: <Widget>[
              Flexible(
                child: Text(
                  group.levelName.toUpperCase(),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: Color(0xFF1E293B),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$count élève(s)',
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
        ),
      ));
      for (final StudentsDossiersClassGroup cg in group.classes) {
        out.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: <Widget>[
              Container(
                width: 4,
                height: 12,
                decoration: BoxDecoration(
                  color: const Color(0xFF3B82F6),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  '${cg.className} · ${cg.students.length} élève(s)',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
            ],
          ),
        ));
        for (final StudentsDossiersStudent s in cg.students) {
          out.add(Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _StudentCard(student: s, onTap: () {
              final int idx = (_students ?? const <StudentsDossiersStudent>[]).indexWhere(
                  (StudentsDossiersStudent x) => x.id == s.id);
              _openStudent(idx);
            }),
          ));
        }
      }
    }
    return out;
  }

  Widget _chipRow(List<_ChipItem> items, String selected, ValueChanged<String> onSelect) {
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 7),
        itemBuilder: (BuildContext context, int i) {
          final _ChipItem item = items[i];
          final bool active = item.id == selected;
          return Material(
            color: active ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(17),
            child: InkWell(
              onTap: () => onSelect(item.id),
              borderRadius: BorderRadius.circular(17),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(17),
                  border: Border.all(
                    color: active ? HelmPalette.navySite : HelmPalette.borderLight,
                  ),
                ),
                child: Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: active ? Colors.white : HelmPalette.graphite700,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ChipItem {
  final String id;
  final String label;
  const _ChipItem({required this.id, required this.label});
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte élève de la liste (réplique de la carte web : en-tête avatar + statut,
// naissance/sexe, NPI, classe, pied « Voir le dossier complet »)
// ─────────────────────────────────────────────────────────────────────────────
class _StudentCard extends StatelessWidget {
  const _StudentCard({required this.student, required this.onTap});

  final StudentsDossiersStudent student;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg, Color border})? badge =
        _kStatus[student.status] ?? _kStatus['ACTIVE'];
    final int? age = _ageOf(student.dateOfBirth);
    return HelmCard(
      onTap: onTap,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // En-tête
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: Color(0x80F8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
              border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[Color(0xFFDBEAFE), Color(0xFFE0E7FF)],
                    ),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  alignment: Alignment.center,
                  child: student.photoUrl != null && student.photoUrl!.isNotEmpty
                      ? Image.network(
                          student.photoUrl!,
                          width: 44,
                          height: 44,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => _initialsText(),
                        )
                      : _initialsText(),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        student.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        (student.matricule ?? '').isNotEmpty
                            ? student.matricule!
                            : 'Sans matricule',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontFamily: 'monospace',
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _Pill(
                  label: badge?.label ?? student.status,
                  bg: badge?.bg ?? const Color(0xFFF1F5F9),
                  fg: badge?.fg ?? HelmPalette.graphite700,
                  border: badge?.border,
                ),
              ],
            ),
          ),
          // Corps
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _MiniInfo(
                        label: 'Naissance',
                        value: (student.dateOfBirth ?? '').isEmpty
                            ? null
                            : '${_fmtDate(student.dateOfBirth)}${age != null ? ' ($age ans)' : ''}',
                      ),
                    ),
                    Expanded(
                      child: _MiniInfo(label: 'Sexe', value: student.genderLabel),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    const Icon(Icons.task_alt, size: 13, color: Color(0xFF64748B)),
                    const SizedBox(width: 5),
                    const Text('NPI',
                        style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                    const Spacer(),
                    (student.npi ?? '').isNotEmpty
                        ? Flexible(
                            child: Text(
                              student.npi!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w500,
                                color: Color(0xFF059669),
                              ),
                            ),
                          )
                        : const Row(
                            children: <Widget>[
                              Icon(Icons.error_outline,
                                  size: 12, color: Color(0xFFD97706)),
                              SizedBox(width: 4),
                              Text('Non renseigné',
                                  style: TextStyle(
                                      fontSize: 11, color: Color(0xFFD97706))),
                            ],
                          ),
                  ],
                ),
                if ((student.enrollments.firstWhere(
                          (StudentsDossiersEnrollmentRow e) => (e.classId ?? '').isNotEmpty,
                          orElse: () => const StudentsDossiersEnrollmentRow(id: '', status: ''),
                        ).className ?? '')
                    .isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Row(
                    children: <Widget>[
                      const Text('Classe',
                          style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                      const Spacer(),
                      Flexible(
                        child: Text(
                          student.enrollments
                              .firstWhere((StudentsDossiersEnrollmentRow e) =>
                                  (e.classId ?? '').isNotEmpty)
                              .className!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          // Pied
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
              border: Border(top: BorderSide(color: Color(0xFFF1F5F9))),
            ),
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(Icons.remove_red_eye_outlined, size: 12, color: HelmPalette.navy600),
                SizedBox(width: 5),
                Text(
                  'Voir le dossier complet',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.navy600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _initialsText() => Text(
        student.initials,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: HelmPalette.navy600,
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// Détail « dossier numérique de l'élève » — 7 sections (StudentDossierContent)
// ═══════════════════════════════════════════════════════════════════════════
class StudentsDossiersDetailView extends ConsumerStatefulWidget {
  const StudentsDossiersDetailView({
    super.key,
    required this.student,
    required this.position,
    required this.total,
    required this.onBack,
    required this.onNavigate,
  });

  final StudentsDossiersStudent student;
  final int position;
  final int total;
  final VoidCallback onBack;
  final ValueChanged<int> onNavigate;

  @override
  ConsumerState<StudentsDossiersDetailView> createState() =>
      _StudentsDossiersDetailViewState();
}

class _StudentsDossiersDetailViewState
    extends ConsumerState<StudentsDossiersDetailView> {
  bool _loaded = false;
  StudentsDossiersDossier? _dossier;
  List<StudentsDossiersDocument> _documents = const <StudentsDossiersDocument>[];
  List<StudentsDossiersMovement> _movements = const <StudentsDossiersMovement>[];
  StudentsDossiersIdCard? _card;

  /// ⭐ 2026-12-16 — Élève AFFICHÉ : fusion de l'élève de liste (base) avec la
  ///    section `identity` du dossier agrégat (prioritaire dès qu'un champ
  ///    y est renseigné). Fin des fiches où date de naissance / lieu /
  ///    nationalité / NPI restent vides alors qu'ils sont bien enregistrés
  ///    (le parent et l'admin voient maintenant les mêmes valeurs que le web
  ///    StudentDossierContent, qui lit l'agrégat complet).
  StudentsDossiersStudent get _effectiveStudent {
    final StudentsDossiersStudent base = widget.student;
    final StudentsDossiersStudent? idn = _dossier?.identity;
    if (idn == null) return base;
    String? pick(String? a, String? b) => (a != null && a.isNotEmpty) ? a : b;
    return StudentsDossiersStudent(
      id: base.id.isNotEmpty ? base.id : idn.id,
      firstName: idn.firstName.isNotEmpty ? idn.firstName : base.firstName,
      lastName: idn.lastName.isNotEmpty ? idn.lastName : base.lastName,
      matricule: pick(idn.matricule, base.matricule),
      studentCode: pick(idn.studentCode, base.studentCode),
      npi: pick(idn.npi, base.npi),
      gender: pick(idn.gender, base.gender),
      dateOfBirth: pick(idn.dateOfBirth, base.dateOfBirth),
      placeOfBirth: pick(idn.placeOfBirth, base.placeOfBirth),
      nationality: pick(idn.nationality, base.nationality),
      address: pick(idn.address, base.address),
      photoUrl: pick(idn.photoUrl, base.photoUrl),
      status: idn.status.isNotEmpty ? idn.status : base.status,
      regimeType: pick(idn.regimeType, base.regimeType),
      guardians: base.guardians.isNotEmpty ? base.guardians : idn.guardians,
      enrollments: base.enrollments.isNotEmpty ? base.enrollments : idn.enrollments,
    );
  }

  final List<GlobalKey> _sectionKeys =
      List<GlobalKey>.generate(7, (int i) => GlobalKey());

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loaded = false);
    final StudentsDossiersRepository repo = ref.read(studentsDossiersRepositoryProvider);
    final String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    final List<dynamic> res = await Future.wait(<Future<dynamic>>[
      repo.dossier(widget.student.id),
      repo.documents(widget.student.id),
      repo.movementHistory(widget.student.id),
      repo.idCard(widget.student.id, yearId),
    ]);
    if (!mounted) return;
    final StudentsDossiersDossier? dossier = res[0] as StudentsDossiersDossier?;
    final List<StudentsDossiersDocument>? docs = res[1] as List<StudentsDossiersDocument>?;
    final List<StudentsDossiersMovement>? history = res[2] as List<StudentsDossiersMovement>?;
    setState(() {
      _dossier = dossier;
      _documents = (docs != null && docs.isNotEmpty)
          ? docs
          : (dossier?.documents ?? const <StudentsDossiersDocument>[]);
      _movements = history ?? const <StudentsDossiersMovement>[];
      _card = res[3] as StudentsDossiersIdCard?;
      _loaded = true;
    });
  }

  void _scrollToSection(int i) {
    final BuildContext? ctx = _sectionKeys[i].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 320),
        alignment: 0.02,
      );
    } else {
      // ⭐ 2026-12-23 — section pas encore montée (liste longue, images en
      //  cours) : nouvelle tentative après le frame suivant, sinon le saut
      //  échouait silencieusement et la fiche semblait « bloquée ».
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final BuildContext? retry = _sectionKeys[i].currentContext;
        if (retry != null) {
          Scrollable.ensureVisible(
            retry,
            duration: const Duration(milliseconds: 320),
            alignment: 0.02,
          );
        }
      });
    }
  }

  /// ⭐ 2026-12-11 (parité 100 % web StudentDossierContent) — « Télécharger le
  /// dossier complet (PDF + documents joints) » : GET /students/:id/
  /// academic-dossier?academicYearId=… — le backend renvoie un PDF, ou une
  /// ARCHIVE ZIP (dossier + documents joints) quand l'élève en a (parité web
  /// 1.0.18). Téléchargement binaire authentifié via l'API NestJS DIRECTE
  /// (aucune dépendance au domaine web) + enregistrement dans Téléchargements.
  Future<void> _downloadDossierPdf() async {
    final String? yearId =
        ref.read(authControllerProvider).tenant?.academicYearId;
    final Dio dio = ref.read(apiClientProvider).dio;
    await ExportService.runWithLoader(
      context,
      'Génération du dossier complet…',
      'Dossier complet enregistré dans Téléchargements.',
      () async {
        final Response<List<int>> res = await dio.get<List<int>>(
          '/students/${widget.student.id}/academic-dossier',
          queryParameters: <String, dynamic>{
            if (yearId != null && yearId.isNotEmpty) 'academicYearId': yearId,
          },
          options: Options(
            responseType: ResponseType.bytes,
            sendTimeout: const Duration(seconds: 30),
            receiveTimeout: const Duration(seconds: 120),
          ),
        );
        final dynamic d = res.data;
        final Uint8List bytes = d is Uint8List
            ? d
            : Uint8List.fromList((d as List<int>?) ?? const <int>[]);
        if (bytes.isEmpty) return false;
        // PDF ou ZIP selon le Content-Type (archive quand documents joints).
        final String ct =
            (res.headers.value('content-type') ?? '').toLowerCase();
        final bool isZip = ct.contains('zip');
        String slug(String raw) => raw
            .trim()
            .replaceAll(RegExp(r'\s+'), '-')
            .replaceAll(RegExp(r'[^\w\-]'), '');
        final String base = 'dossier-'
            '${slug(widget.student.lastName.isEmpty ? 'eleve' : widget.student.lastName)}-'
            '${slug(widget.student.firstName)}-'
            '${slug(widget.student.matricule ?? 'eleve')}';
        // ⭐ 2026-12-13 (parité web) — « Télécharger » = fichier SAUVEGARDÉ
        //    dans Téléchargements publics (plus de feuille de partage).
        return ExportService.saveToDownloads(
          bytes: bytes,
          fileName: isZip ? '$base.zip' : '$base.pdf',
          shareText: 'Dossier complet de ${widget.student.firstName} '
              '${widget.student.lastName}',
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final StudentsDossiersStudent student = _effectiveStudent;
    final StudentsDossiersDossier dossier = _dossier ?? const StudentsDossiersDossier();
    final List<StudentsDossiersGuardianLink> guardians =
        dossier.guardians.isNotEmpty ? dossier.guardians : student.guardians;
    final List<StudentsDossiersEnrollmentRow> enrollments =
        dossier.enrollments.isNotEmpty ? dossier.enrollments : student.enrollments;
    final ({String label, Color bg, Color fg, Color border})? st =
        _kStatus[student.status] ?? _kStatus['ACTIVE'];
    final String currentClass = enrollments.isNotEmpty
        ? (enrollments.first.className ?? 'Non affectée')
        : 'Non affectée';
    final String yearName = enrollments.isNotEmpty
        ? (enrollments.first.yearName ?? '—')
        : '—';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        // ═══ EN-TÊTE DU DOSSIER ═══
        FadeSlideIn(
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: const LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[Color(0xFF0D1F6E), HelmPalette.navy900],
              ),
              boxShadow: HelmPalette.cardShadow,
            ),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    _HeaderGhostButton(
                      icon: Icons.arrow_back,
                      label: 'Retour',
                      onTap: widget.onBack,
                    ),
                    // ⭐ 2026-12-11 (parité web StudentDossierContent) —
                    //    « Télécharger le dossier complet (PDF + documents
                    //    joints) » — PDF backend ou archive ZIP.
                    _HeaderGhostButton(
                      icon: Icons.picture_as_pdf_outlined,
                      label: 'Dossier complet',
                      onTap: _downloadDossierPdf,
                    ),
                    if (widget.total > 1) ...<Widget>[
                      const SizedBox(width: 8),
                      _HeaderGhostButton(
                        icon: Icons.chevron_left,
                        onTap: widget.position > 1
                            ? () => widget.onNavigate(widget.position - 2)
                            : null,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          '${widget.position} / ${widget.total}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontFamily: 'monospace',
                            color: Color(0xB3FFFFFF),
                          ),
                        ),
                      ),
                      _HeaderGhostButton(
                        icon: Icons.chevron_right,
                        onTap: widget.position < widget.total
                            ? () => widget.onNavigate(widget.position)
                            : null,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Container(
                      width: 56,
                      height: 56,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                        border: Border.all(color: Colors.white.withValues(alpha: 0.4), width: 2),
                      ),
                      alignment: Alignment.center,
                      child: student.photoUrl != null && student.photoUrl!.isNotEmpty
                          ? Image.network(
                              student.photoUrl!,
                              width: 56,
                              height: 56,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Text(
                                student.initials,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0D1F6E),
                                ),
                              ),
                            )
                          : Text(
                              student.initials,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0D1F6E),
                              ),
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            student.displayName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: 0.3,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 6,
                            runSpacing: 5,
                            children: <Widget>[
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  (student.matricule ?? '').isNotEmpty
                                      ? student.matricule!
                                      : 'Sans matricule',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontFamily: 'monospace',
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.9),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.5)),
                                ),
                                child: const Text(
                                  'DOSSIER NUMÉRIQUE DE L\u2019ÉLÈVE',
                                  style: TextStyle(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0D1F6E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // ═══ BANDEAU D'INFORMATION CLÉ ═══
        FadeSlideIn(
          delay: const Duration(milliseconds: 60),
          child: HelmCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _KeyTile(
                        icon: Icons.assignment_outlined,
                        label: 'Statut',
                        value: st?.label ?? student.status,
                      ),
                    ),
                    Expanded(
                      child: _KeyTile(
                        icon: Icons.school_outlined,
                        label: 'Classe actuelle',
                        value: currentClass,
                      ),
                    ),
                  ],
                ),
                const Divider(height: 1, color: Color(0xFFF1F5F9)),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _KeyTile(
                        icon: Icons.calendar_today_outlined,
                        label: 'Année',
                        value: yearName,
                      ),
                    ),
                    Expanded(
                      child: _KeyTile(
                        icon: Icons.tag,
                        label: 'NPI',
                        value: (student.npi ?? '').isNotEmpty ? student.npi! : 'Non renseigné',
                        warn: (student.npi ?? '').isEmpty,
                      ),
                    ),
                  ],
                ),
                const Divider(height: 1, color: Color(0xFFF1F5F9)),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _KeyTile(
                        icon: Icons.account_balance_wallet_outlined,
                        label: 'Régime',
                        value: student.regimeLabel,
                      ),
                    ),
                    Expanded(
                      child: _KeyTile(
                        icon: Icons.groups_2_outlined,
                        label: 'Responsables',
                        value: '${guardians.length}',
                        warn: guardians.isEmpty,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // ═══ SOMMAIRE ═══
        SizedBox(
          height: 32,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: 7,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (BuildContext context, int i) {
              const List<({String num, String label})> sections = <({String num, String label})>[
                (num: 'I', label: 'Identité & administration'),
                (num: 'II', label: 'Responsables légaux'),
                (num: 'III', label: 'Parcours scolaire'),
                (num: 'IV', label: 'Résultats & bulletins'),
                (num: 'V', label: 'Frais & paiements'),
                (num: 'VI', label: 'Assiduité & discipline'),
                (num: 'VII', label: 'Documents & carte'),
              ];
              return Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  onTap: () => _scrollToSection(i),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 15,
                          height: 15,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: const Color(0xFFE2E8F0),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            sections[i].num,
                            style: const TextStyle(
                              fontSize: 7.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          sections[i].label,
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        if (!_loaded) ...<Widget>[
          const ShimmerBox(width: double.infinity, height: 180, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 140, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 220, radius: 14),
        ] else ...<Widget>[
          // ═══ I. IDENTITÉ & SITUATION ADMINISTRATIVE ═══
          _SectionCard(
            sectionKey: _sectionKeys[0],
            num: 'I',
            icon: Icons.person_outline,
            title: 'Identité & situation administrative',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const _ColumnLabel(icon: Icons.person_outline, label: 'État civil'),
                _Row(label: 'Nom / Prénom', value: '${student.lastName} ${student.firstName}'),
                _Row(label: 'Date de naissance', value: _fmtDate(student.dateOfBirth)),
                _Row(label: 'Lieu de naissance', value: student.placeOfBirth ?? '—'),
                _Row(label: 'Sexe', value: student.genderLabel),
                _Row(label: 'Nationalité', value: student.nationality ?? '—'),
                _Row(
                  label: 'Adresse',
                  value: (student.address ?? '').isNotEmpty
                      ? student.address!
                      : (guardians.isNotEmpty ? (guardians.first.address ?? '—') : '—'),
                ),
                const SizedBox(height: 12),
                const _ColumnLabel(icon: Icons.assignment_outlined, label: 'Administration'),
                _Row(
                  label: 'Matricule',
                  value: (student.matricule ?? student.studentCode ?? '').isEmpty
                      ? '—'
                      : student.matriculeOrCode,
                  mono: true,
                ),
                _Row(
                  label: 'N° de dossier',
                  value: student.studentCode ?? student.matricule ?? 'N/A',
                  mono: true,
                ),
                _Row(
                  label: 'NPI',
                  value: (student.npi ?? '').isNotEmpty ? student.npi! : 'Non renseigné',
                  mono: true,
                  color: (student.npi ?? '').isNotEmpty
                      ? const Color(0xFF059669)
                      : const Color(0xFFD97706),
                ),
                _Row(label: 'Statut administratif', value: st?.label ?? student.status),
                _Row(label: 'Régime scolaire', value: student.regimeLabel),
                _Row(
                  label: 'Source du dossier',
                  value: (student.matricule ?? '').isNotEmpty
                      ? 'Admission / Inscription'
                      : 'Création directe',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ═══ II. RESPONSABLES LÉGAUX ═══
          _SectionCard(
            sectionKey: _sectionKeys[1],
            num: 'II',
            icon: Icons.groups_2_outlined,
            title: 'Responsables légaux',
            child: guardians.isNotEmpty
                ? Column(
                    children: <Widget>[
                      for (int i = 0; i < guardians.length; i++)
                        Padding(
                          padding: EdgeInsets.only(bottom: i == guardians.length - 1 ? 0 : 10),
                          child: _GuardianCard(link: guardians[i]),
                        ),
                    ],
                  )
                : Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: const Text(
                    'Aucun responsable légal enregistré — ajoutez-le depuis Élèves & Scolarité → Familles → Responsables (le compte portail parent est créé en même temps).',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.45,
                      color: Color(0xFF92400E),
                    ),
                  ),
                ),
          ),
          const SizedBox(height: 12),

          // ═══ III. PARCOURS SCOLAIRE ═══
          _SectionCard(
            sectionKey: _sectionKeys[2],
            num: 'III',
            icon: Icons.account_balance_outlined,
            title: 'Parcours scolaire — année par année',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (dossier.originatingAdmission != null &&
                    ((dossier.originatingAdmission!.previousSchool ?? '').isNotEmpty ||
                        (dossier.originatingAdmission!.previousLevel ?? '').isNotEmpty))
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFC7D2FE)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Row(
                          children: <Widget>[
                            Icon(Icons.apartment, size: 14, color: Color(0xFF4338CA)),
                            SizedBox(width: 6),
                            Text(
                              'ÉCOLE D\u2019ORIGINE (AVANT L\u2019ENTRÉE DANS L\u2019ÉTABLISSEMENT)',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF4338CA),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _MiniInfo(
                          label: 'Établissement précédent',
                          value: dossier.originatingAdmission!.previousSchool ?? '—',
                        ),
                        const SizedBox(height: 6),
                        _MiniInfo(
                          label: 'Niveau précédent',
                          value: dossier.originatingAdmission!.previousLevel ?? '—',
                        ),
                        const SizedBox(height: 6),
                        _MiniInfo(
                          label: 'Motif du changement',
                          value: dossier.originatingAdmission!.changeReason ?? '—',
                        ),
                      ],
                    ),
                  ),
                if (enrollments.isEmpty)
                  const _EmptyHint(
                    icon: Icons.school_outlined,
                    text: 'Aucune inscription enregistrée',
                  )
                else
                  for (int i = 0; i < enrollments.length; i++)
                    Padding(
                      padding: EdgeInsets.only(bottom: i == enrollments.length - 1 ? 0 : 8),
                      child: _EnrollmentCard(row: enrollments[i]),
                    ),
                if (_movements.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 14),
                  const _ColumnLabel(
                    icon: Icons.history,
                    label: 'Chronologie des mouvements',
                  ),
                  for (final StudentsDossiersMovement m in _movements.take(12))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: const Color(0xFFCBD5E1),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _kActions[m.action]?.label ??
                                (m.action.isEmpty ? '—' : m.action),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: _kActions[m.action]?.color ?? const Color(0xFF475569),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            _fmtDate(m.date),
                            style: const TextStyle(
                              fontSize: 10,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ═══ IV. RÉSULTATS & BULLETINS ═══
          _SectionCard(
            sectionKey: _sectionKeys[3],
            num: 'IV',
            icon: Icons.menu_book_outlined,
            title: 'Résultats & bulletins — traçabilité année par année',
            child: dossier.reportCards.isEmpty
                ? Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: const Column(
                      children: <Widget>[
                        Icon(Icons.menu_book_outlined,
                            size: 26, color: Color(0xFFCBD5E1)),
                        SizedBox(height: 6),
                        Text(
                          'Aucun bulletin enregistré pour cet élève',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      ..._reportCardGroups(dossier),
                      if (dossier.academicRecords.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 14),
                        const _ColumnLabel(icon: Icons.summarize_outlined, label: 'Synthèse annuelle enregistrée'),
                        for (final StudentsDossiersAcademicRecord r in dossier.academicRecords)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: const Color(0xFFF1F5F9)),
                              ),
                              child: Column(
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          '${r.yearName ?? '—'} · ${r.className ?? '—'}',
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF334155),
                                          ),
                                        ),
                                      ),
                                      Text(
                                        r.isMaternelle
                                            ? 'Évaluation qualitative'
                                            : 'Moyenne ${_avg2(r.averageScore)}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: r.isMaternelle
                                              ? const Color(0xFF9333EA)
                                              : const Color(0xFF0D1F6E),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: <Widget>[
                                      Text('Rang ${r.isMaternelle ? '—' : (r.rank ?? '—')}',
                                          style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                                      const Spacer(),
                                      Text('Absences ${r.totalAbsences} · Incidents ${r.totalIncidents}',
                                          style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
          ),
          const SizedBox(height: 12),

          // ═══ V. FRAIS & PAIEMENTS ═══
          _SectionCard(
            sectionKey: _sectionKeys[4],
            num: 'V',
            icon: Icons.account_balance_wallet_outlined,
            title: 'Frais & paiements — année par année',
            child: (dossier.financeByYear.isEmpty || dossier.financeGlobal == null)
                ? const _EmptyHint(
                    icon: Icons.account_balance_wallet_outlined,
                    text: 'Aucun compte financier enregistré pour cet élève',
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      _financeGlobalBox(dossier.financeGlobal!),
                      const SizedBox(height: 12),
                      for (final StudentsDossiersFinanceYear y in dossier.financeByYear)
                        _financeYearBox(y),
                    ],
                  ),
          ),
          const SizedBox(height: 12),

          // ═══ VI. ASSIDUITÉ & DISCIPLINE ═══
          _SectionCard(
            sectionKey: _sectionKeys[5],
            num: 'VI',
            icon: Icons.directions_run_outlined,
            title: 'Assiduité & discipline',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (dossier.disciplinarySummaries.isNotEmpty)
                  for (final StudentsDossiersDiscipline s in dossier.disciplinarySummaries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFF1F5F9)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              (s.yearName ?? '—').toUpperCase(),
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF64748B),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: <Widget>[
                                Expanded(child: _StatLine(label: 'Absences', value: s.absencesCount, warn: s.absencesCount > 10)),
                                Expanded(child: _StatLine(label: 'Non justifiées', value: s.unjustifiedAbsences, warn: s.unjustifiedAbsences > 5)),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Row(
                              children: <Widget>[
                                Expanded(child: _StatLine(label: 'Incidents', value: s.incidentsCount, warn: s.incidentsCount > 3)),
                                Expanded(child: _StatLine(label: 'Sanctions', value: s.sanctionsCount, warn: s.sanctionsCount > 0)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                if (dossier.disciplinarySummaries.isEmpty &&
                    dossier.recentAbsences.isEmpty &&
                    dossier.recentIncidents.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFA7F3D0)),
                    ),
                    child: const Row(
                      children: <Widget>[
                        Icon(Icons.directions_run_outlined,
                            size: 16, color: Color(0xFF059669)),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Aucun événement d\u2019assiduité ou de discipline enregistré — dossier propre.',
                            style: TextStyle(fontSize: 11.5, color: Color(0xFF065F46)),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (dossier.recentAbsences.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  _ColumnLabel(
                    icon: Icons.event_busy,
                    label: 'Dernières absences (${dossier.recentAbsences.length})',
                  ),
                  for (final StudentsDossiersAbsence a in dossier.recentAbsences.take(6))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: a.isJustified
                                  ? const Color(0xFF34D399)
                                  : const Color(0xFFFB7185),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(_fmtDate(a.date),
                              style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(a.absenceType ?? 'Absence',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
                          ),
                          Text(
                            a.isJustified ? 'Justifiée' : 'Non justifiée',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: a.isJustified
                                  ? const Color(0xFF059669)
                                  : const Color(0xFFE11D48),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                if (dossier.recentIncidents.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  _ColumnLabel(
                    icon: Icons.warning_amber_outlined,
                    label: 'Derniers incidents (${dossier.recentIncidents.length})',
                  ),
                  for (final StudentsDossiersIncident inc in dossier.recentIncidents.take(6))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFBBF24),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(_fmtDate(inc.actionDate),
                              style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${inc.actionType ?? 'Incident'}${(inc.reason ?? '').isNotEmpty ? ' · ${inc.reason}' : ''}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ═══ VII. DOCUMENTS & CARTE SCOLAIRE ═══
          _SectionCard(
            sectionKey: _sectionKeys[6],
            num: 'VII',
            icon: Icons.description_outlined,
            title: 'Documents & carte scolaire',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const _ColumnLabel(icon: Icons.task_alt, label: 'Pièces du dossier'),
                const SizedBox(height: 6),
                if (_documents.isEmpty)
                  const _EmptyHint(
                    icon: Icons.description_outlined,
                    text: 'Aucun document dans le dossier',
                  )
                else
                  for (final StudentsDossiersDocument doc in _documents)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: const Color(0xFFF1F5F9)),
                        ),
                        child: Row(
                          children: <Widget>[
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(color: const Color(0xFFE2E8F0)),
                              ),
                              child: const Icon(Icons.description_outlined,
                                  size: 14, color: Color(0xFF64748B)),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    doc.typeLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                  Text(
                                    '${doc.fileName ?? '—'} · ${_fmtDate(doc.createdAt)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      color: Color(0xFF94A3B8),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                const SizedBox(height: 12),
                const _ColumnLabel(icon: Icons.assignment_outlined, label: 'Carte scolaire'),
                const SizedBox(height: 6),
                if (_card == null)
                  const _EmptyHint(
                    icon: Icons.credit_card,
                    text: 'Aucune carte scolaire générée pour cette année',
                  )
                else
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            const Icon(Icons.credit_card, size: 16, color: Color(0xFF0D1F6E)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'N° ${_card!.cardNumber ?? '—'}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  fontFamily: 'monospace',
                                  color: Color(0xFF0D1F6E),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Émise le : ${_fmtDate(_card!.generatedAt)} · Expire le : ${_fmtDate(_card!.validUntil)}',
                          style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          // ⭐ 2026-12-23 — PIED DE FICHE EXPLICITE (fin du « bloqué à
          //  l'étape 7 ») : la fiche se termine TOUJOURS par un rappel du
          //  téléchargement « Dossier complet » + un marqueur de fin — la
          //  fin de la liste n'est plus ambiguë (l'utilisateur voyait la
          //  dernière section sans savoir si le contenu s'arrêtait là).
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextButton.icon(
                  onPressed: _downloadDossierPdf,
                  icon: const Icon(Icons.picture_as_pdf_outlined,
                      size: 16, color: Color(0xFF0D1F6E)),
                  label: const Text(
                    'Télécharger le dossier complet (PDF + documents joints)',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0D1F6E),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Center(
                  child: Text(
                    '— Fin du dossier — ${student.firstName} ${student.lastName}',
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  // ── Bulletins groupés par année puis période (comme le web) ──
  List<Widget> _reportCardGroups(StudentsDossiersDossier dossier) {
    final Map<String, List<StudentsDossiersReportCard>> byYear =
        <String, List<StudentsDossiersReportCard>>{};
    final List<String> yearOrder = <String>[];
    for (final StudentsDossiersReportCard rc in dossier.reportCards) {
      if (!byYear.containsKey(rc.yearName)) yearOrder.add(rc.yearName);
      byYear.putIfAbsent(rc.yearName, () => <StudentsDossiersReportCard>[]).add(rc);
    }
    final List<Widget> out = <Widget>[];
    for (final String year in yearOrder) {
      final List<StudentsDossiersReportCard> list = byYear[year]!;
      final ({String label, Color bg, Color fg}) cycle = switch (list.first.cycle) {
        'MATERNELLE' => (
            label: 'Maternelle — évaluation qualitative (TS / S / PS)',
            bg: const Color(0xFFF5F3FF),
            fg: const Color(0xFF6D28D9),
          ),
        'SECONDAIRE' => (
            label: 'Secondaire — évaluation quantitative /20 avec coefficients',
            bg: const Color(0xFFEEF2FF),
            fg: const Color(0xFF4338CA),
          ),
        _ => (
            label: 'Primaire — évaluation quantitative /20 (coef. 1)',
            bg: const Color(0xFFEFF6FF),
            fg: HelmPalette.navy700,
          ),
      };
      out.add(Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 8),
        child: Row(
          children: <Widget>[
            Container(
              width: 5,
              height: 14,
              decoration: BoxDecoration(
                color: const Color(0xFF0D1F6E),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                year.toUpperCase(),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF334155),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: cycle.bg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: cycle.fg.withValues(alpha: 0.25)),
                ),
                child: Text(
                  cycle.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 8.5, fontWeight: FontWeight.w700, color: cycle.fg),
                ),
              ),
            ),
          ],
        ),
      ));
      for (final StudentsDossiersReportCard rc in list) {
        out.add(_ReportCardBox(rc: rc));
      }
    }
    return out;
  }

  // ── Récapitulatif global (bandeau navy) ──
  Widget _financeGlobalBox(StudentsDossiersFinanceGlobal g) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[Color(0xFF0D1F6E), HelmPalette.navy900],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.account_balance_wallet_outlined,
                  size: 14, color: Color(0xB3FFFFFF)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'RÉCAPITULATIF GLOBAL — ${g.yearsCount} AN(S) DANS L\u2019ÉTABLISSEMENT',
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: Color(0xB3FFFFFF),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Barème normal cumulé : ${_money(g.standardTotal)}',
            style: const TextStyle(fontSize: 11, color: Color(0xE6FFFFFF)),
          ),
          const SizedBox(height: 2),
          Text(
            g.hasReduction
                ? 'Réduction : Oui — ${_money(g.reductionTotal)} (${g.reductionPercent.toStringAsFixed(0)} %)'
                : 'Réduction : Aucune',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: g.hasReduction ? const Color(0xFF67E8F9) : const Color(0xB3FFFFFF),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Net cumulé après réduction : ${_money(g.netDue)}',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(child: _GlobalStat(label: 'Total dû', value: _money(g.totalDue), color: Colors.white)),
              Expanded(child: _GlobalStat(label: 'Arriérés', value: g.arrears > 0 ? _money(g.arrears) : '—', color: const Color(0xFFFCD34D))),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(child: _GlobalStat(label: 'Total payé', value: _money(g.totalPaid), color: const Color(0xFF6EE7B7))),
              Expanded(child: _GlobalStat(label: 'Solde restant', value: _money(g.balance), color: g.balance > 0 ? const Color(0xFFFDA4AF) : const Color(0xFF6EE7B7))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _financeYearBox(StudentsDossiersFinanceYear y) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: <Widget>[
                Container(width: 5, height: 14, decoration: BoxDecoration(color: const Color(0xFF0D1F6E), borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    y.yearName.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF334155),
                    ),
                  ),
                ),
                if (y.accountStatus != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Text(
                      'Compte ${y.accountStatus == 'ACTIVE' ? 'actif' : y.accountStatus}',
                      style: const TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // Traçabilité du barème (montants normalement dus)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xE6EFF6FF),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: const Color(0xFFDBEAFE)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'TRAÇABILITÉ DU BARÈME — MONTANTS NORMALEMENT DUS',
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          Expanded(child: _BaremeCell(label: 'Barème normal', value: _money(y.standardTotal))),
                          Expanded(child: _BaremeCell(label: 'Inscription', value: y.inscriptionStandard > 0 ? _money(y.inscriptionStandard) : '—')),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: <Widget>[
                          Expanded(child: _BaremeCell(label: 'Réinscription', value: y.reinscriptionStandard > 0 ? _money(y.reinscriptionStandard) : '—')),
                          Expanded(child: _BaremeCell(label: 'Scolarité', value: y.tuitionStandard > 0 ? _money(y.tuitionStandard) : '—')),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: <Widget>[
                          Expanded(child: _BaremeCell(label: 'Autres frais', value: y.otherStandard > 0 ? _money(y.otherStandard) : '—')),
                          Expanded(child: _BaremeCell(label: 'Net dû', value: _money(y.netDue))),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        y.hasReduction
                            ? 'Réduction appliquée : Oui — ${_money(y.reductionTotal)} (${y.reductionPercent.toStringAsFixed(0)} %)'
                            : 'Réduction appliquée : Aucune · Total dû après réduction : ${_money(y.netDue)}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: y.hasReduction ? const Color(0xFF0E7490) : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(child: _MiniStat(label: 'Total dû', value: _money(y.totalDue), color: const Color(0xFF1E293B))),
                    Expanded(child: _MiniStat(label: 'Réduction', value: y.reductionTotal > 0 ? _money(y.reductionTotal) : '—', color: const Color(0xFF0E7490))),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Expanded(child: _MiniStat(label: 'Arriérés', value: y.arrearsAmount > 0 ? _money(y.arrearsAmount) : '—', color: const Color(0xFFDC2626))),
                    Expanded(child: _MiniStat(label: 'Payé', value: _money(y.totalPaid), color: const Color(0xFF059669))),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Expanded(child: _MiniStat(label: 'Reste à solder', value: _money(y.balance), color: y.balance > 0 ? const Color(0xFFDC2626) : const Color(0xFF059669))),
                    const Expanded(child: SizedBox()),
                  ],
                ),
                if (y.carriedArrears > 0) ...<Widget>[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: Text(
                      'dont ${_money(y.carriedArrears)} d\u2019arriérés reportés des années antérieures',
                      style: const TextStyle(fontSize: 10, color: Color(0xFFB45309)),
                    ),
                  ),
                ],
                if (y.breakdowns.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  const _ColumnLabel(icon: Icons.receipt_long_outlined, label: 'Lignes de frais'),
                  for (final StudentsDossiersFinanceBreakdown b in y.breakdowns)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              b.name ?? '—',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                            ),
                          ),
                          Text(
                            'Dû ${_money(b.appliedAmount)}',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF334155),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'Reste ${_money(b.remainingAmount)}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: b.remainingAmount > 0
                                  ? const Color(0xFFBE123C)
                                  : const Color(0xFF047857),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                if (y.transactions.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  _ColumnLabel(
                    icon: Icons.account_balance_wallet_outlined,
                    label: 'Dernières transactions (${y.transactions.length})',
                  ),
                  for (final StudentsDossiersFinanceTx t in y.transactions.take(5))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 24,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: const Color(0xFFD1FAE5),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(Icons.account_balance_wallet,
                                  size: 12, color: Color(0xFF059669)),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _money(t.amount),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF334155),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${_fmtDate(t.createdAt)} · ${t.paymentMethod ?? '—'}${(t.reference ?? '').isNotEmpty ? ' · réf. ${t.reference}' : ''}',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Petits widgets d'affichage partagés du détail
// ─────────────────────────────────────────────────────────────────────────────
class _HeaderGhostButton extends StatelessWidget {
  const _HeaderGhostButton({required this.icon, this.label, this.onTap});

  final IconData icon;
  final String? label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: label != null ? 10 : 6,
            vertical: 6,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 14, color: Colors.white),
              if (label != null) ...<Widget>[
                const SizedBox(width: 5),
                Text(
                  label!,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFE2E8F0),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.bg, required this.fg, this.border});

  final String label;
  final Color bg;
  final Color fg;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: border != null ? Border.all(color: border!) : null,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

class _MiniInfo extends StatelessWidget {
  const _MiniInfo({required this.label, this.value});

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8)),
        ),
        const SizedBox(height: 1),
        Text(
          (value == null || value!.isEmpty) ? '—' : value!,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: Color(0xFF334155),
          ),
        ),
      ],
    );
  }
}

class _KeyTile extends StatelessWidget {
  const _KeyTile({required this.icon, required this.label, required this.value, this.warn = false});

  final IconData icon;
  final String label;
  final String value;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 14, color: warn ? const Color(0xFFF59E0B) : const Color(0xFF94A3B8)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF94A3B8),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: warn ? const Color(0xFFD97706) : const Color(0xFF334155),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, this.mono = false, this.color});

  final String label;
  final String value;
  final bool mono;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final String display = value.isEmpty ? '—' : value;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              color: Color(0xFF94A3B8),
            ),
          ),
          const Spacer(),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              display,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                fontFamily: mono ? 'monospace' : null,
                color: color ?? const Color(0xFF334155),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ColumnLabel extends StatelessWidget {
  const _ColumnLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 12, color: const Color(0xFFCBD5E1)),
          const SizedBox(width: 5),
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFFCBD5E1),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.num,
    required this.title,
    required this.icon,
    required this.child,
    this.sectionKey,
  });

  final String num;
  final String title;
  final IconData icon;
  final Widget child;
  final GlobalKey? sectionKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: sectionKey,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[Color(0xFFF8FAFC), Color(0xFFEFF6FF)],
              ),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D1F6E),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    num,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Icon(icon, size: 15, color: const Color(0xFF0D1F6E)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: child,
          ),
        ],
      ),
    );
  }
}

class _GuardianCard extends StatelessWidget {
  const _GuardianCard({required this.link});

  final StudentsDossiersGuardianLink link;

  @override
  Widget build(BuildContext context) {
    final bool primary = link.isPrimary;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: primary ? const Color(0xE6EFF6FF) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: primary ? const Color(0xFFBFDBFE) : const Color(0xFFF1F5F9)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Text(
              link.initials,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: Color(0xFF64748B),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        link.fullName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                    ),
                    if (primary) ...<Widget>[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF3B82F6),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'PRINCIPAL',
                          style: TextStyle(
                            fontSize: 7.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  link.relationship.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 9,
                    color: Color(0xFF94A3B8),
                  ),
                ),
                const SizedBox(height: 6),
                if ((link.phone ?? '').isNotEmpty)
                  Row(
                    children: <Widget>[
                      const Icon(Icons.phone_outlined, size: 12, color: Color(0xFF475569)),
                      const SizedBox(width: 5),
                      Text(link.phone!, style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                    ],
                  ),
                if ((link.email ?? '').isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Row(
                    children: <Widget>[
                      const Icon(Icons.mail_outline, size: 12, color: Color(0xFF475569)),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          link.email!,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                        ),
                      ),
                    ],
                  ),
                ],
                if ((link.address ?? '').isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Row(
                    children: <Widget>[
                      const Icon(Icons.location_on_outlined, size: 12, color: Color(0xFF64748B)),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          link.address!,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EnrollmentCard extends StatelessWidget {
  const _EnrollmentCard({required this.row});

  final StudentsDossiersEnrollmentRow row;

  @override
  Widget build(BuildContext context) {
    final bool active = row.status == 'ACTIVE';
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  row.yearName ?? '—',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                decoration: BoxDecoration(
                  color: active ? const Color(0xFFECFDF5) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: active ? const Color(0xFFA7F3D0) : const Color(0xFFE2E8F0)),
                ),
                child: Text(
                  _kEnrollStatus[row.status] ?? (row.status.isEmpty ? '—' : row.status),
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: active ? const Color(0xFF047857) : const Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Expanded(child: _MiniInfo(label: 'Niveau', value: row.levelName ?? '—')),
              Expanded(child: _MiniInfo(label: 'Classe', value: (row.className ?? '').isEmpty ? 'Non affectée' : row.className)),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Expanded(child: _MiniInfo(label: 'Type', value: _kEnrollType[row.enrollmentType] ?? row.enrollmentType ?? '—')),
              Expanded(child: _MiniInfo(label: 'Inscription', value: _fmtDate(row.enrollmentDate))),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReportCardBox extends StatelessWidget {
  const _ReportCardBox({required this.rc});

  final StudentsDossiersReportCard rc;

  ({String label, Color color}) _mention() {
    final double? avg = rc.overallAverage;
    if (avg == null) return (label: '—', color: const Color(0xFF94A3B8));
    if (avg >= 16) return (label: 'Très Bien', color: const Color(0xFF059669));
    if (avg >= 14) return (label: 'Bien', color: const Color(0xFF059669));
    if (avg >= 12) return (label: 'Assez Bien', color: const Color(0xFF0284C7));
    if (avg >= 10) return (label: 'Passable', color: const Color(0xFFD97706));
    return (label: 'Insuffisant', color: const Color(0xFFE11D48));
  }

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg})? st = _kRcStatus[rc.status];
    final ({String label, Color color}) mention = _mention();
    final double totalCoef = rc.items.fold<double>(0, (double s, StudentsDossiersRcItem it) => s + (it.coefficient ?? 1));

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  rc.periodLabel,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF334155),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: st?.bg ?? const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  st?.label ?? (rc.status ?? '—'),
                  style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    color: st?.fg ?? const Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (rc.cycle == 'MATERNELLE')
            Row(
              children: <Widget>[
                const Text('Appréciation globale',
                    style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
                const Spacer(),
                if ((rc.qualitativeOverall ?? '').isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: _kQualiBg[rc.qualitativeOverall] ?? const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: (_kQualiFg[rc.qualitativeOverall] ?? const Color(0xFF475569)).withValues(alpha: 0.3)),
                    ),
                    child: Text(
                      '${rc.qualitativeOverall} · ${_kQuali[rc.qualitativeOverall] ?? rc.qualitativeOverall}',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: _kQualiFg[rc.qualitativeOverall] ?? const Color(0xFF475569),
                      ),
                    ),
                  )
                else
                  const Text('—', style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
              ],
            )
          else
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: <Widget>[
                Text(
                  '${rc.cycle == 'SECONDAIRE' ? 'Moyenne générale' : 'Moyenne'} ${_avg2(rc.overallAverage)}/20',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0D1F6E),
                  ),
                ),
                Text(
                  'Mention ${mention.label}',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: mention.color),
                ),
                if (rc.rank != null && rc.rank!.isNotEmpty)
                  Text(
                    'Rang ${rc.rank}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF334155),
                    ),
                  ),
                if (rc.cycle == 'SECONDAIRE' && totalCoef > 0)
                  Text(
                    'Σ coef. ${totalCoef.toStringAsFixed(0)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF334155),
                    ),
                  ),
              ],
            ),
          if (rc.items.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.only(top: 6),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: Column(
                children: <Widget>[
                  for (int i = 0; i < rc.items.length && i < 14; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              rc.items[i].subject ?? '—',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                            ),
                          ),
                          if (rc.cycle == 'MATERNELLE')
                            Text(
                              rc.items[i].qualitativeCode ?? '—',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: _kQualiFg[rc.items[i].qualitativeCode] ?? const Color(0xFF94A3B8),
                              ),
                            )
                          else ...<Widget>[
                            Text(
                              _avg2(rc.items[i].average),
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: (rc.items[i].average ?? 0) >= 10
                                    ? const Color(0xFF047857)
                                    : const Color(0xFFDC2626),
                              ),
                            ),
                            if (rc.cycle == 'SECONDAIRE') ...<Widget>[
                              const SizedBox(width: 8),
                              Text(
                                'coef. ${rc.items[i].coefficient?.toStringAsFixed(0) ?? '1'}',
                                style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                              ),
                            ],
                            // ⭐ 2026-12-23 — rang matière (calculé côté API
                            //  dans la classe ; repli : rank stocké).
                            if ((rc.items[i].rank ?? '').isNotEmpty) ...<Widget>[
                              const SizedBox(width: 8),
                              Text(
                                'rang ${rc.items[i].rank}',
                                style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatLine extends StatelessWidget {
  const _StatLine({required this.label, required this.value, this.warn = false});

  final String label;
  final int value;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
        const Spacer(),
        Text(
          '$value',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: warn ? const Color(0xFFD97706) : const Color(0xFF334155),
          ),
        ),
      ],
    );
  }
}

class _BaremeCell extends StatelessWidget {
  const _BaremeCell({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: const Color(0xFFDBEAFE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            style: const TextStyle(fontSize: 8, color: Color(0xFF94A3B8)),
          ),
          const SizedBox(height: 1),
          Text(
            value,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 8,
              fontWeight: FontWeight.w800,
              color: Color(0xFF94A3B8),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color),
          ),
        ],
      ),
    );
  }
}

class _GlobalStat extends StatelessWidget {
  const _GlobalStat({required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 8,
              fontWeight: FontWeight.w800,
              color: Color(0xB3FFFFFF),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: color),
          ),
        ],
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        children: <Widget>[
          Icon(icon, size: 28, color: const Color(0xFFCBD5E1)),
          const SizedBox(height: 8),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
          ),
        ],
      ),
    );
  }
}

