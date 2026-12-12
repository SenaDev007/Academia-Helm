import 'package:flutter/material.dart';

import '../theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Modèles de session & d'annuaire — structures alignées sur les réponses
// réelles de l'API (auth, portails publics, analytique consolidée).
// ═══════════════════════════════════════════════════════════════════════════

num? _num(dynamic v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v.replaceAll(',', '.'));
  return null;
}

String? _str(dynamic v) => v is String ? v : (v == null ? null : '$v');

// ─────────────────────────────────────────────────────────────────────────────
// Utilisateur
// ─────────────────────────────────────────────────────────────────────────────
class UserModel {
  final String id;
  final String email;
  final String firstName;
  final String lastName;
  final String role;
  final String? tenantId;
  final String? avatarUrl;

  /// ⭐ DOUBLE CASQUETTE (parité web `AuthSession.User`) — profil Teacher
  /// rattaché au compte (secrétaire/comptable qui enseigne aussi).
  /// Alimenté par le login enseignant et par `POST /portal/auth/switch-portal`
  /// ; indispensable au portail enseignant (classes, pédagogie, examens).
  final String? teacherId;
  final String? teacherMatricule;

  const UserModel({
    required this.id,
    required this.email,
    required this.firstName,
    required this.lastName,
    required this.role,
    this.tenantId,
    this.avatarUrl,
    this.teacherId,
    this.teacherMatricule,
  });

  factory UserModel.fromJson(Map<String, dynamic> json) => UserModel(
        id: _str(json['id']) ?? '',
        email: _str(json['email']) ?? '',
        firstName: _str(json['firstName']) ?? '',
        lastName: _str(json['lastName']) ?? '',
        role: _str(json['role']) ?? '',
        tenantId: _str(json['tenantId']),
        avatarUrl: _str(json['avatarUrl']),
        teacherId: _str(json['teacherId']),
        teacherMatricule: _str(json['teacherMatricule']),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'email': email,
        'firstName': firstName,
        'lastName': lastName,
        'role': role,
        'tenantId': tenantId,
        'avatarUrl': avatarUrl,
        'teacherId': teacherId,
        'teacherMatricule': teacherMatricule,
      };

  String get fullName {
    final String name = '$firstName $lastName'.trim();
    return name.isEmpty ? email : name;
  }

  String get initials {
    final String a = firstName.isNotEmpty ? firstName[0] : '';
    final String b = lastName.isNotEmpty ? lastName[0] : '';
    final String res = (a + b).toUpperCase();
    return res.isEmpty ? 'AH' : res;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tenant (école)
// ─────────────────────────────────────────────────────────────────────────────
class TenantModel {
  final String id;
  final String name;
  final String slug;
  final String? subdomain;
  final String? academicYearId;
  final String? academicYearName;

  const TenantModel({
    required this.id,
    required this.name,
    required this.slug,
    this.subdomain,
    this.academicYearId,
    this.academicYearName,
  });

  factory TenantModel.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? year = json['academicYear'] is Map<String, dynamic>
        ? json['academicYear'] as Map<String, dynamic>
        : null;
    return TenantModel(
      id: _str(json['id']) ?? _str(json['tenantId']) ?? '',
      name: _str(json['name']) ?? _str(json['tenantName']) ?? '',
      slug: _str(json['slug']) ?? '',
      subdomain: _str(json['subdomain']),
      academicYearId: year != null ? _str(year['id']) : _str(json['academicYearId']),
      academicYearName: year != null ? _str(year['name']) : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'slug': slug,
        'subdomain': subdomain,
        'academicYearId': academicYearId,
        'academicYearName': academicYearName,
      };
}

// ─────────────────────────────────────────────────────────────────────────────
// École publique (annuaire du portail — /api/public/schools/list)
// ─────────────────────────────────────────────────────────────────────────────
class PublicSchool {
  final String id;
  final String name;
  final String slug;
  final String? subdomain;
  final String? logoUrl;
  final String? city;
  final String? schoolType;
  final String? country;

  const PublicSchool({
    required this.id,
    required this.name,
    required this.slug,
    this.subdomain,
    this.logoUrl,
    this.city,
    this.schoolType,
    this.country,
  });

  /// Le backend tolère plusieurs formats : tableau simple, `{schools:[…]}`,
  /// `{tenants:[…]}`, timeout `{error:'timeout'}`.
  static List<PublicSchool> listFromResponse(dynamic data) {
    dynamic list = data;
    if (data is Map<String, dynamic>) {
      list = data['schools'] ?? data['tenants'] ?? data['data'] ?? const [];
    }
    if (list is! List) return const <PublicSchool>[];
    return list
        .whereType<Map<String, dynamic>>()
        .map(PublicSchool.fromJson)
        .where((PublicSchool s) => s.name.isNotEmpty)
        .toList();
  }

  factory PublicSchool.fromJson(Map<String, dynamic> json) {
    final String slug = _str(json['slug']) ?? _str(json['subdomain']) ?? '';
    return PublicSchool(
      id: _str(json['id']) ?? _str(json['tenantId']) ?? '',
      name:
          _str(json['name']) ?? _str(json['schoolName']) ?? _str(json['tenantName']) ?? '',
      slug: slug,
      subdomain: _str(json['subdomain']),
      logoUrl: _str(json['logoUrl']),
      city: _str(json['city']),
      schoolType: _str(json['schoolType']),
      country: _str(json['country']),
    );
  }

  /// Slug effectif (même logique que `handleContinue` web).
  String get effectiveSlug => slug.isNotEmpty ? slug : (subdomain ?? '');

  String get typeLabel {
    switch (schoolType) {
      case 'PRIMAIRE':
        return 'Primaire';
      case 'SECONDAIRE':
        return 'Secondaire';
      case 'MIXTE':
        return 'Primaire & Secondaire';
      default:
        return schoolType ?? '';
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Branding du tenant (adaptation automatique des couleurs par école)
// ─────────────────────────────────────────────────────────────────────────────
class TenantBranding {
  final String name;
  final String slug;
  final String? logoUrl;
  final Color primary;
  final Color secondary;
  final String? city;
  final String? schoolType;

  const TenantBranding({
    required this.name,
    required this.slug,
    this.logoUrl,
    required this.primary,
    required this.secondary,
    this.city,
    this.schoolType,
  });

  /// Construit le branding depuis l'école choisie sur le portail.
  /// Les couleurs ne sont connues qu'après login (profil tenant) ; avant
  /// cela on garde la palette officielle.
  factory TenantBranding.fromSchool(PublicSchool school) => TenantBranding(
        name: school.name,
        slug: school.effectiveSlug,
        logoUrl: school.logoUrl,
        primary: HelmPalette.navy800,
        secondary: HelmPalette.gold500,
        city: school.city,
        schoolType: school.schoolType,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Analytique consolidée du groupe (Vue stratégique promoteur)
// GET /api/analytics/consolidated
// ─────────────────────────────────────────────────────────────────────────────
class GroupConsolidated {
  final num totalStudents;
  final num totalTeachers;
  final num totalRevenue;
  final num unpaidAmount;
  final String currency;
  final num averageRecoveryRate;

  const GroupConsolidated({
    required this.totalStudents,
    required this.totalTeachers,
    required this.totalRevenue,
    required this.unpaidAmount,
    required this.currency,
    required this.averageRecoveryRate,
  });

  factory GroupConsolidated.fromJson(Map<String, dynamic> json) =>
      GroupConsolidated(
        totalStudents: _num(json['totalStudents']) ?? 0,
        totalTeachers: _num(json['totalTeachers']) ?? 0,
        totalRevenue: _num(json['totalRevenue']) ?? 0,
        unpaidAmount: _num(json['unpaidAmount']) ?? 0,
        currency: _str(json['currency']) ?? 'XOF',
        averageRecoveryRate: _num(json['averageRecoveryRate']) ?? 0,
      );
}

class GroupSchoolKpi {
  final String tenantId;
  final String tenantName;
  final String schoolName;
  final String slug;
  final String? city;
  final String? logoUrl;
  final String periodLabel;
  final num totalStudents;
  final num totalTeachers;
  final num totalRevenue;
  final num unpaidAmount;
  final num recoveryRate;
  final String currency;

  const GroupSchoolKpi({
    required this.tenantId,
    required this.tenantName,
    required this.schoolName,
    required this.slug,
    this.city,
    this.logoUrl,
    required this.periodLabel,
    required this.totalStudents,
    required this.totalTeachers,
    required this.totalRevenue,
    required this.unpaidAmount,
    required this.recoveryRate,
    required this.currency,
  });

  factory GroupSchoolKpi.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> kpi =
        json['kpi'] is Map<String, dynamic> ? json['kpi'] as Map<String, dynamic> : const {};
    return GroupSchoolKpi(
      tenantId: _str(json['tenantId']) ?? '',
      tenantName: _str(json['tenantName']) ?? '',
      schoolName: _str(json['schoolName']) ?? _str(json['tenantName']) ?? '',
      slug: _str(json['slug']) ?? '',
      city: _str(json['city']),
      logoUrl: _str(json['logoUrl']),
      periodLabel: _str(json['periodLabel']) ?? '',
      totalStudents: _num(kpi['totalStudents']) ?? 0,
      totalTeachers: _num(kpi['totalTeachers']) ?? 0,
      totalRevenue: _num(kpi['totalRevenue']) ?? 0,
      unpaidAmount: _num(kpi['unpaidAmount']) ?? 0,
      recoveryRate: _num(kpi['recoveryRate']) ?? 0,
      currency: _str(kpi['currency']) ?? 'XOF',
    );
  }
}

class ConsolidatedKpi {
  final int totalSchools;
  final String periodLabel;
  final GroupConsolidated consolidated;
  final List<GroupSchoolKpi> bySchool;

  const ConsolidatedKpi({
    required this.totalSchools,
    required this.periodLabel,
    required this.consolidated,
    required this.bySchool,
  });

  factory ConsolidatedKpi.fromJson(Map<String, dynamic> json) =>
      ConsolidatedKpi(
        totalSchools: (_num(json['totalSchools']) ?? 0).toInt(),
        periodLabel: _str(json['periodLabel']) ?? '',
        consolidated: json['consolidated'] is Map<String, dynamic>
            ? GroupConsolidated.fromJson(json['consolidated'] as Map<String, dynamic>)
            : const GroupConsolidated(
                totalStudents: 0,
                totalTeachers: 0,
                totalRevenue: 0,
                unpaidAmount: 0,
                currency: 'XOF',
                averageRecoveryRate: 0,
              ),
        bySchool: (json['bySchool'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(GroupSchoolKpi.fromJson)
            .toList(),
      );
}
