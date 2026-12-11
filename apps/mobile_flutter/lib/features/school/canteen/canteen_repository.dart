import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository CANTINE — parité 100 % avec le module web routé
// (`ShopCanteenModulePage mode='canteen'` → 12 sous-modules).
//
// Chaque méthode consomme EXACTEMENT le même endpoint NestJS que le BFF web
// (apps/web-app/src/app/api/modules-complementaires/canteen/** → proxy vers
// /modules-complementaires/canteen/*) → mêmes données, même rendu.
//
// Référence backend :
//   apps/api-server/src/modules-complementaires/modules-complementaires.controller.ts (§9.1)
//   apps/api-server/src/modules-complementaires/services/canteen.service.ts
// Signatures vérifiées le 2026-12-11.
// ═══════════════════════════════════════════════════════════════════════════

// ─── Helpers de parsing tolérants ────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num? _n(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

bool _b(dynamic v) => v == true || v == 'true' || v == 1 || v == '1';

/// « Nom Prénom » depuis un objet imbriqué {firstName, lastName} — sûr si null.
String? _nestedName(dynamic obj) {
  if (obj is Map<String, dynamic>) {
    final String? ln = _s(obj['lastName']);
    final String? fn = _s(obj['firstName']);
    final String full = '${ln ?? ''} ${fn ?? ''}'.trim();
    return full.isEmpty ? null : full;
  }
  return null;
}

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

// ─── Modèles ─────────────────────────────────────────────────────────────────

/// Statistiques du tableau de bord — miroir getDashboardStats du backend.
/// ⚠️ Formes réelles du service : recentActivity = {id,label,time},
///     alerts = objets incidents bruts {id,incidentType,description,severity,createdAt}.
class CanteenStats {
  final int enrolledStudents;
  final int mealsToday;
  final int stockAlerts;
  final String? hygieneScore;
  final List<({String label, String value})> todayMenu;
  final List<({String label, String time})> recentActivity;
  final List<({String type, String title, String desc, String time})> alerts;

  const CanteenStats({
    required this.enrolledStudents,
    required this.mealsToday,
    required this.stockAlerts,
    this.hygieneScore,
    required this.todayMenu,
    required this.recentActivity,
    required this.alerts,
  });

  factory CanteenStats.fromJson(Map<String, dynamic> json) {
    final List<Map<String, dynamic>> menu = _asMapList(json['todayMenu']);
    final List<Map<String, dynamic>> activity = _asMapList(json['recentActivity']);
    final List<Map<String, dynamic>> alerts = _asMapList(json['alerts']);
    return CanteenStats(
      enrolledStudents: _i(json['enrolledStudents'] ?? json['enrolled']),
      mealsToday: _i(json['mealsToday'] ?? json['meals']),
      stockAlerts: _i(json['stockAlerts'] ?? json['lowStock']),
      hygieneScore: _s(json['hygieneScore']),
      todayMenu: menu
          .map((Map<String, dynamic> m) => (
                label: _s(m['label']) ?? '',
                value: _s(m['value']) ?? '—',
              ))
          .toList(),
      recentActivity: activity
          .map((Map<String, dynamic> m) => (
                // ⭐ Forme réelle du backend : {id,label,time} — la forme
                //    {student,time,status} était une supposition (tuiles vides).
                label: _s(m['label'] ?? m['student'] ?? m['title']) ?? 'Événement',
                time: _s(m['time'] ?? m['createdAt']) ?? '',
              ))
          .toList(),
      alerts: alerts
          .map((Map<String, dynamic> m) => (
                // ⭐ Forme réelle : incidents bruts {incidentType, description}
                type: _s(m['type'] ?? m['incidentType'] ?? m['severity']) ?? 'INFO',
                title: _s(m['title'] ?? m['incidentType']) ?? 'Incident',
                desc: _s(m['desc'] ?? m['description']) ?? '',
                time: _s(m['time'] ?? m['createdAt']) ?? '',
              ))
          .toList(),
    );
  }
}

/// Menu d'un jour — miroir MenuItem du web (champs défensifs).
class CanteenMenu {
  final String id;
  final String? date;
  final String? period; // PETIT_DEJEUNER | DEJEUNER | GOUTER
  final String? main; // plat principal
  final String? side; // accompagnement
  final String? status; // PUBLISHED | DRAFT | MODIFIED
  final num? price;

  const CanteenMenu({
    required this.id,
    this.date,
    this.period,
    this.main,
    this.side,
    this.status,
    this.price,
  });

  bool get isPublished => status == 'PUBLISHED';
  bool get isDraft => status == 'DRAFT';

  String get statusLabel {
    switch (status) {
      case 'PUBLISHED':
        return 'Publié';
      case 'DRAFT':
        return 'Brouillon';
      case 'MODIFIED':
        return 'Modifié';
      default:
        return status ?? '—';
    }
  }

  String get periodLabel {
    switch (period) {
      case 'PETIT_DEJEUNER':
        return 'Petit Déjeuner';
      case 'DEJEUNER':
        return 'Déjeuner';
      case 'GOUTER':
        return 'Goûter';
      default:
        return period ?? '—';
    }
  }

  factory CanteenMenu.fromJson(Map<String, dynamic> json) => CanteenMenu(
        id: _s(json['id']) ?? '',
        date: _s(json['date'] ?? json['menuDate'] ?? json['serviceDate']),
        period: _s(json['period'] ?? json['mealType'] ?? json['mealPeriod']),
        main: _s(json['main'] ?? json['mainPlate'] ?? json['mainCourse'] ?? json['dish']),
        side: _s(json['side'] ?? json['sideDish'] ?? json['accompaniment'] ?? json['dishes']),
        status: _s(json['status']),
        price: _n(json['price'] ?? json['estimatedCost'] ?? json['unitPrice']),
      );
}

/// Élève inscrit à la cantine — miroir Enrollment du web.
class CanteenEnrollment {
  final String id;
  final String? studentId; // ⭐ requis pour POST /canteen/meal-services
  final String studentName;
  final String? matricule;
  final String? className;
  final String? plan;
  final String? regime;
  final String? parentName;
  final String? requestedAt;
  final String status; // PENDING | VALIDATED | REJECTED | ACTIVE

  const CanteenEnrollment({
    required this.id,
    this.studentId,
    required this.studentName,
    this.matricule,
    this.className,
    this.plan,
    this.regime,
    this.parentName,
    this.requestedAt,
    required this.status,
  });

  bool get isPending =>
      status == 'PENDING' || status == 'EN_ATTENTE';

  String get statusLabel {
    switch (status.toUpperCase()) {
      case 'PENDING':
      case 'EN_ATTENTE':
        return 'En attente';
      case 'VALIDATED':
      case 'ACTIVE':
        return 'Validé';
      case 'REJECTED':
        return 'Rejeté';
      default:
        return status;
    }
  }

  factory CanteenEnrollment.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? student =
        json['student'] is Map<String, dynamic>
            ? json['student'] as Map<String, dynamic>
            : null;
    return CanteenEnrollment(
      id: _s(json['id']) ?? '',
      studentId: _s(json['studentId'] ?? student?['id']),
      studentName: _s(json['student'] is String ? json['student'] : null) ??
          _nestedName(json['student']) ??
          _s(json['studentName'] ?? json['name']) ??
          'Élève',
      matricule: _s(json['matricule'] ?? student?['matricule']),
      className: _s(json['class'] ?? json['className'] ??
          (student?['class'] is Map ? (student?['class'] as Map)['name'] : null)),
      plan: _s(json['plan'] ?? json['subscription'] ?? json['formula']),
      regime: _s(json['regime'] ?? json['diet'] ?? json['regimeAlimentaire']),
      parentName: _s(json['parentName']) ?? _nestedName(json['parent']),
      requestedAt: _s(json['requestedAt'] ?? json['createdAt']),
      status: (_s(json['status']) ?? 'VALIDATED').toUpperCase(),
    );
  }
}

/// Présence repas du jour — miroir Attendance du web.
class CanteenAttendance {
  final String id;
  final String studentName;
  final String? className;
  final String? time;
  final String status; // SERVI | NON_SERVI | REFUSED
  final String? mealType;
  final String? note;

  const CanteenAttendance({
    required this.id,
    required this.studentName,
    this.className,
    this.time,
    required this.status,
    this.mealType,
    this.note,
  });

  String get statusLabel {
    switch (status.toUpperCase()) {
      case 'SERVI':
        return 'Servi';
      case 'NON_SERVI':
        return 'Non Servi';
      case 'REFUSED':
        return 'Refusé';
      default:
        return status;
    }
  }

  factory CanteenAttendance.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? student =
        json['student'] is Map<String, dynamic>
            ? json['student'] as Map<String, dynamic>
            : null;
    return CanteenAttendance(
      id: _s(json['id']) ?? '',
      studentName: _s(json['student'] is String ? json['student'] : null) ??
          _nestedName(json['student']) ??
          _s(json['studentName']) ??
          'Élève',
      className: _s(json['className'] ??
          (student?['class'] is Map ? (student?['class'] as Map)['name'] : null)),
      time: _s(json['time'] ?? json['servedAt'] ?? json['createdAt']),
      status: (_s(json['status']) ?? 'NON_SERVI').toUpperCase(),
      mealType: _s(json['mealType'] ?? json['meal_type']),
      note: _s(json['note'] ?? json['notes']),
    );
  }
}

/// Régime alimentaire / profil — miroir Diet du web.
class CanteenDiet {
  final String id;
  final String studentName;
  final String? className;
  final String regime; // Standard | Végétarien | Sans porc | Sans gluten
  final String? severity; // CRITICAL | HIGH | MEDIUM | LOW
  final bool medical; // PAI
  final List<String> forbiddenFoods;

  const CanteenDiet({
    required this.id,
    required this.studentName,
    this.className,
    required this.regime,
    this.severity,
    required this.medical,
    required this.forbiddenFoods,
  });

  factory CanteenDiet.fromJson(Map<String, dynamic> json) {
    final dynamic forbidden = json['forbiddenFoods'] ??
        json['allergens'] ?? json['forbidden_foods'];
    return CanteenDiet(
      id: _s(json['id']) ?? '',
      studentName: _s(json['student'] is String ? json['student'] : null) ??
          _nestedName(json['student']) ??
          _s(json['studentName']) ??
          'Élève',
      className: _s(json['className'] ??
          (json['student'] is Map<String, dynamic>
              ? ((json['student'] as Map<String, dynamic>)['class'] is Map
                  ? ((json['student'] as Map<String, dynamic>)['class'] as Map)['name']
                  : null)
              : null)),
      regime: _s(json['regime'] ?? json['dietType'] ?? json['type']) ?? 'Standard',
      severity: _s(json['severity']),
      medical: _b(json['medical'] ?? json['isMedical'] ?? json['pai']),
      forbiddenFoods: forbidden is List
          ? forbidden.map((dynamic e) => e.toString()).toList()
          : const <String>[],
    );
  }
}

/// Paiement cantine — miroir Payment du web.
class CanteenPayment {
  final String id;
  final String studentName;
  final num amount;
  final num? paidAmount;
  final String method;
  final String status; // PAYE | EN_ATTENTE | PARTIEL | RETARD
  final String? period;
  final String? date;

  const CanteenPayment({
    required this.id,
    required this.studentName,
    required this.amount,
    this.paidAmount,
    required this.method,
    required this.status,
    this.period,
    this.date,
  });

  String get statusLabel {
    switch (status.toUpperCase()) {
      case 'PAYE':
      case 'PAID':
        return 'Payé';
      case 'EN_ATTENTE':
      case 'PENDING':
        return 'En attente';
      case 'PARTIEL':
      case 'PARTIAL':
        return 'Partiel';
      case 'RETARD':
      case 'LATE':
        return 'Retard';
      default:
        return status;
    }
  }

  String get methodLabel {
    switch (method.toUpperCase()) {
      case 'CASH':
      case 'ESPECES':
        return 'Espèces';
      case 'MOBILE_MONEY':
        return 'Mobile Money';
      case 'CARD':
      case 'CARTE':
        return 'Carte bancaire';
      case 'TRANSFER':
      case 'VIREMENT':
        return 'Virement';
      default:
        return method;
    }
  }

  factory CanteenPayment.fromJson(Map<String, dynamic> json) {
    return CanteenPayment(
      id: _s(json['id']) ?? '',
      studentName: _s(json['student'] is String ? json['student'] : null) ??
          _nestedName(json['student']) ??
          _s(json['studentName']) ??
          'Élève',
      amount: _n(json['amount'] ?? json['totalAmount']) ?? 0,
      paidAmount: _n(json['paidAmount'] ?? json['amountPaid']),
      method: _s(json['method'] ?? json['paymentMethod'] ?? json['mode']) ?? 'CASH',
      status: (_s(json['status']) ?? 'EN_ATTENTE').toUpperCase(),
      period: _s(json['period'] ?? json['abonnement']),
      date: _s(json['date'] ?? json['paymentDate'] ?? json['createdAt']),
    );
  }
}

/// Article de stock — miroir Stock du web.
class CanteenStock {
  final String id;
  final String name;
  final String? category;
  final int quantity;
  final String? unit;
  final int alertThreshold;
  final bool fresh;
  final String? lastEntry;

  const CanteenStock({
    required this.id,
    required this.name,
    this.category,
    required this.quantity,
    this.unit,
    required this.alertThreshold,
    required this.fresh,
    this.lastEntry,
  });

  String get statusLabel {
    if (quantity <= 0) return 'Critique';
    if (quantity <= alertThreshold) return 'Faible';
    return 'OK';
  }

  factory CanteenStock.fromJson(Map<String, dynamic> json) => CanteenStock(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['itemName'] ?? json['product']) ?? 'Article',
        category: _s(json['category']),
        quantity: _i(json['quantity'] ?? json['currentQuantity'] ?? json['qty']),
        unit: _s(json['unit']),
        alertThreshold: _i(json['alertThreshold'] ?? json['minQuantity'] ?? json['threshold']),
        fresh: _b(json['fresh'] ?? json['isFresh']) ||
            _s(json['category'])?.toLowerCase() == 'frais',
        lastEntry: _s(json['lastEntry'] ?? json['updatedAt']),
      );
}

/// Fournisseur — miroir Supplier du web.
class CanteenSupplier {
  final String id;
  final String name;
  final String? category;
  final String? contact;
  final String? phone;
  final String? email;
  final num? rating;
  final int orders;

  const CanteenSupplier({
    required this.id,
    required this.name,
    this.category,
    this.contact,
    this.phone,
    this.email,
    this.rating,
    required this.orders,
  });

  factory CanteenSupplier.fromJson(Map<String, dynamic> json) =>
      CanteenSupplier(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['raisonSociale']) ?? 'Fournisseur',
        category: _s(json['category'] ?? json['type']),
        contact: _s(json['contact']),
        phone: _s(json['phone'] ?? json['telephone']),
        email: _s(json['email']),
        rating: _n(json['rating'] ?? json['note']),
        orders: _i(json['orders'] ?? json['_count']?['orders']),
      );
}

/// Incident hygiène/sécurité — miroir Incident du web.
class CanteenIncident {
  final String id;
  final String type;
  final String severity;
  final String description;
  final String? studentName;
  final String status; // OPEN | RESOLVED
  final String? date;

  const CanteenIncident({
    required this.id,
    required this.type,
    required this.severity,
    required this.description,
    this.studentName,
    required this.status,
    this.date,
  });

  String get statusLabel =>
      status.toUpperCase() == 'RESOLVED' ? 'Résolu' : 'En cours';
  bool get isOpen => status.toUpperCase() != 'RESOLVED';

  factory CanteenIncident.fromJson(Map<String, dynamic> json) =>
      CanteenIncident(
        id: _s(json['id']) ?? '',
        type: _s(json['type'] ?? json['incidentType']) ?? 'Autre',
        severity: _s(json['severity']) ?? 'Faible',
        description: _s(json['description']) ?? '',
        studentName: _s(json['student'] is String ? json['student'] : null) ??
            _nestedName(json['student']),
        status: (_s(json['status']) ?? 'OPEN').toUpperCase(),
        date: _s(json['date'] ?? json['createdAt']),
      );
}

/// Paramètres cantine — miroir CanteenSettings du web.
class CanteenSettings {
  final String? breakfastTime; // 07:30
  final String? lunchTime; // 12:00
  final String? snackTime; // 15:30
  final String? dinnerTime; // 19:00 (internat)
  final bool advancePaymentRequired;
  final bool allowOccasionalMeals;
  final bool notifyMenuPublished;
  final bool notifyAllergyAlert;
  final bool notifyLowStock;

  const CanteenSettings({
    this.breakfastTime,
    this.lunchTime,
    this.snackTime,
    this.dinnerTime,
    required this.advancePaymentRequired,
    required this.allowOccasionalMeals,
    required this.notifyMenuPublished,
    required this.notifyAllergyAlert,
    required this.notifyLowStock,
  });

  factory CanteenSettings.fromJson(Map<String, dynamic> json) {
    return CanteenSettings(
      breakfastTime: _s(json['breakfastTime'] ?? json['serviceTimes']?['breakfast'] ?? '07:30'),
      lunchTime: _s(json['lunchTime'] ?? json['serviceTimes']?['lunch'] ?? '12:00'),
      snackTime: _s(json['snackTime'] ?? json['serviceTimes']?['snack'] ?? '15:30'),
      dinnerTime: _s(json['dinnerTime'] ?? json['serviceTimes']?['dinner'] ?? '19:00'),
      advancePaymentRequired: _b(json['advancePaymentRequired'] ?? json['advancePayment'] ?? true),
      allowOccasionalMeals: _b(json['allowOccasionalMeals'] ?? json['occasionalMeals'] ?? false),
      notifyMenuPublished: _b(json['notifyMenuPublished'] ?? json['notifications']?['menuPublished'] ?? true),
      notifyAllergyAlert: _b(json['notifyAllergyAlert'] ?? json['notifications']?['allergyAlert'] ?? true),
      notifyLowStock: _b(json['notifyLowStock'] ?? json['notifications']?['lowStock'] ?? true),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'breakfastTime': breakfastTime,
        'lunchTime': lunchTime,
        'snackTime': snackTime,
        'dinnerTime': dinnerTime,
        'advancePaymentRequired': advancePaymentRequired,
        'allowOccasionalMeals': allowOccasionalMeals,
        'notifyMenuPublished': notifyMenuPublished,
        'notifyAllergyAlert': notifyAllergyAlert,
        'notifyLowStock': notifyLowStock,
      };
}

/// Classe (wizard d'inscription) — source GET /classes (paginé).
class CanteenClassRef {
  final String id;
  final String name;
  const CanteenClassRef({required this.id, required this.name});

  factory CanteenClassRef.fromJson(Map<String, dynamic> json) =>
      CanteenClassRef(id: _s(json['id']) ?? '', name: _s(json['name']) ?? 'Classe');
}

/// Élève (wizard d'inscription) — source GET /students?classId=.
class CanteenStudentRef {
  final String id;
  final String name;
  final String? matricule;
  const CanteenStudentRef({required this.id, required this.name, this.matricule});

  factory CanteenStudentRef.fromJson(Map<String, dynamic> json) =>
      CanteenStudentRef(
        id: _s(json['id']) ?? '',
        name: _s(json['fullName'] ?? json['name']) ?? _nestedName(json) ?? 'Élève',
        matricule: _s(json['matricule']),
      );
}

// ─── Spécialités béninoises — copie EXACTE de BENIN_DISHES (CanteenMenus.tsx) ─

const Map<String, List<String>> kBeninDishes = <String, List<String>>{
  'PETIT_DEJEUNER': <String>[
    'Bouillie de maïs (Akassa)',
    'Bouillie de mil',
    'Pain beurre + chocolat chaud',
    'Pain + sardine tomate',
    'Beignets (Ata)',
    'Akara + pain',
    'Pâte de maïs + sauce tomate',
    'Lait + pain + banane',
    'Pain + omelette',
    'Bouillie de sorgho',
  ],
  'DEJEUNER': <String>[
    'Riz au poisson (Djèwou)',
    'Riz sauce tomate + poulet',
    'Riz gras (Wolof)',
    'Pâte de maïs + sauce arachide',
    'Pâte de maïs + sauce tomate',
    'Pâte de manioc + sauce feuilles',
    'Pâte de manioc + sauce arachide',
    'Akassa + sauce poisson',
    'Akassa + sauce tomate + viande',
    'Igname pilée + sauce épina',
    'Attieké + poisson braisé',
    'Spaghetti sauce tomate',
    'Macaroni + poulet',
    "Foufou (pâte d'igname) + sauce",
    'Tô (pâte de maïs) + sauce gombo',
    'Riz + sauce arachide + viande',
    'Riz + légumes + poisson fumé',
    'Pâte blanche + sauce graine',
    'Yam fufu + sauce épinard',
    'Riz au gras + oeuf',
  ],
  'GOUTER': <String>[
    'Beignets + café',
    'Pain + chocolat',
    'Ata (beignets) + jus',
    'Frites + sauce tomate',
    'Croissant + lait',
    'Pain + beurre + confiture',
    'Biscuits + jus de fruit',
    'Maïs grillé + fruit',
  ],
};

// ─── Repository ──────────────────────────────────────────────────────────────

class CanteenRepository {
  CanteenRepository(this._dio);

  final Dio _dio;

  static const String _base = '/modules-complementaires/canteen';

  // ── Dashboard ──

  /// Statistiques — essaie /dashboard puis retombe sur /stats
  /// (logique useModulesDashboard du web).
  Future<CanteenStats?> stats(String academicYearId) async {
    dynamic data = await _get('$_base/dashboard', academicYearId);
    data ??= await _get('$_base/stats', academicYearId);
    if (data is Map<String, dynamic>) {
      final dynamic inner = data['data'] ?? data;
      if (inner is Map<String, dynamic>) return CanteenStats.fromJson(inner);
    }
    return null;
  }

  // ── Menus (CRUD complet — parité CanteenMenus.tsx) ──

  Future<List<CanteenMenu>> menus(String academicYearId,
      {String? date, String? status}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _get(
        '$_base/menus', academicYearId,
        extra: <String, dynamic>{if (date != null) 'date': date, if (status != null) 'status': status}));
    return rows.map(CanteenMenu.fromJson).toList();
  }

  Future<void> createMenu(String academicYearId, Map<String, dynamic> data) async {
    try {
      await _dio.post<dynamic>('$_base/menus',
          queryParameters: <String, dynamic>{'academicYearId': academicYearId},
          data: data);
    } catch (_) {}
  }

  Future<void> updateMenu(String id, Map<String, dynamic> data) async {
    try {
      await _dio.put<dynamic>('$_base/menus/$id', data: data);
    } catch (_) {}
  }

  Future<void> deleteMenu(String id) async {
    try {
      await _dio.delete<dynamic>('$_base/menus/$id');
    } catch (_) {}
  }

  // ── Inscriptions (CRUD + validation — parité CanteenEnrollments.tsx) ──

  Future<List<CanteenEnrollment>> enrollments(String academicYearId,
      {String? search, String? status}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _get(
        '$_base/enrollments', academicYearId,
        extra: <String, dynamic>{
          if (search != null && search.isNotEmpty) 'search': search,
          if (status != null && status.isNotEmpty) 'status': status,
        }));
    return rows.map(CanteenEnrollment.fromJson).toList();
  }

  Future<void> enrollStudent(String academicYearId, String studentId,
      String regime) async {
    try {
      await _dio.post<dynamic>('$_base/enrollments',
          queryParameters: <String, dynamic>{'academicYearId': academicYearId},
          data: <String, dynamic>{'studentId': studentId, 'regime': regime});
    } catch (_) {}
  }

  /// Valider / Rejeter — même appel que le web
  /// (PUT validate {status: 'VALIDATED'|'REJECTED'}).
  Future<void> validateEnrollment(String id, bool accept) async {
    try {
      await _dio.put<dynamic>('$_base/enrollments/$id/validate',
          data: <String, dynamic>{'status': accept ? 'VALIDATED' : 'REJECTED'});
    } catch (_) {}
  }

  Future<void> deleteEnrollment(String id) async {
    try {
      await _dio.delete<dynamic>('$_base/enrollments/$id');
    } catch (_) {}
  }

  // ── Présences / pointage (parité CanteenAttendance.tsx) ──

  /// Présences du jour — ⚠️ `date` REQUIS par l'API (ISO yyyy-MM-dd) :
  /// le web l'envoie toujours ; l'ancien mobile l'omettait (404 silencieux).
  Future<List<CanteenAttendance>> attendance(
      String academicYearId, String dateIso) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _get(
        '$_base/attendance', academicYearId,
        extra: <String, dynamic>{'date': dateIso}));
    return rows.map(CanteenAttendance.fromJson).toList();
  }

  /// Pointage — POST meal-services {studentId, status: SERVI|NON_SERVI, mealType}.
  Future<void> recordMealService(String studentId, bool served,
      {String mealType = 'DEJEUNER'}) async {
    try {
      await _dio.post<dynamic>('$_base/meal-services', data: <String, dynamic>{
        'studentId': studentId,
        'status': served ? 'SERVI' : 'NON_SERVI',
        'mealType': mealType,
      });
    } catch (_) {}
  }

  // ── Régimes & allergies (parité CanteenDiets.tsx) ──

  Future<List<CanteenDiet>> diets() async {
    // ⚠️ `_get` exige 2 arguments positionnels ; '' → pas d'academicYearId
    // (l'API canteen/diets est appelée sans filtre d'année, parité web).
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/diets', ''));
    return rows.map(CanteenDiet.fromJson).toList();
  }

  // ── Paiements (parité CanteenPayments.tsx) ──

  Future<List<CanteenPayment>> payments(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/payments', academicYearId));
    return rows.map(CanteenPayment.fromJson).toList();
  }

  Future<void> recordPayment(String academicYearId, String studentId,
      num amount, String method) async {
    try {
      await _dio.post<dynamic>('$_base/payments',
          queryParameters: <String, dynamic>{'academicYearId': academicYearId},
          data: <String, dynamic>{
            'studentId': studentId,
            'amount': amount,
            'method': method,
          });
    } catch (_) {}
  }

  // ── Stocks (parité CanteenStocks.tsx) ──

  Future<List<CanteenStock>> stocks() async {
    // ⚠️ `_get` exige 2 arguments positionnels ; '' → pas d'academicYearId.
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/stocks', ''));
    return rows.map(CanteenStock.fromJson).toList();
  }

  /// Mouvement de stock — {itemId, quantity, type: 'IN'|'OUT'}.
  Future<void> stockMovement(String itemId, int quantity, bool isEntry) async {
    try {
      await _dio.post<dynamic>('$_base/stocks', data: <String, dynamic>{
        'itemId': itemId,
        'quantity': quantity,
        'type': isEntry ? 'IN' : 'OUT',
      });
    } catch (_) {}
  }

  // ── Fournisseurs (parité CanteenSuppliers.tsx) ──

  Future<List<CanteenSupplier>> suppliers() async {
    // ⚠️ `_get` exige 2 arguments positionnels ; '' → pas d'academicYearId.
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/suppliers', ''));
    return rows.map(CanteenSupplier.fromJson).toList();
  }

  Future<void> createSupplier(String name,
      {String? contact, String? phone}) async {
    try {
      await _dio.post<dynamic>('$_base/suppliers', data: <String, dynamic>{
        'name': name,
        if (contact != null && contact.isNotEmpty) 'contact': contact,
        if (phone != null && phone.isNotEmpty) 'phone': phone,
      });
    } catch (_) {}
  }

  // ── Incidents & hygiène (parité CanteenIncidents.tsx) ──

  Future<List<CanteenIncident>> incidents(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/incidents', academicYearId));
    return rows.map(CanteenIncident.fromJson).toList();
  }

  Future<void> reportIncident(String academicYearId, String type,
      String severity, String description) async {
    try {
      await _dio.post<dynamic>('$_base/incidents',
          queryParameters: <String, dynamic>{'academicYearId': academicYearId},
          data: <String, dynamic>{
            'type': type,
            'severity': severity,
            'description': description,
          });
    } catch (_) {}
  }

  // ── Paramètres (parité CanteenSettings.tsx) ──

  Future<CanteenSettings?> settings() async {
    // ⚠️ `_get` exige 2 arguments positionnels ; '' → pas d'academicYearId
    // (les réglages canteen sont globaux par établissement, comme le web).
    final dynamic data = await _get('$_base/settings', '');
    if (data is Map<String, dynamic>) {
      final dynamic inner = data['data'] ?? data;
      if (inner is Map<String, dynamic>) return CanteenSettings.fromJson(inner);
    }
    return null;
  }

  Future<void> updateSettings(CanteenSettings settings) async {
    try {
      await _dio.put<dynamic>('$_base/settings', data: settings.toJson());
    } catch (_) {}
  }

  // ── Wizard d'inscription (classes + élèves — mêmes endpoints que le web) ──

  /// GET /classes (paginé) — route NestJS réelle (le BFF web /all-classes
  /// proxifie vers elle).
  Future<List<CanteenClassRef>> classes({int limit = 200}) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>('/classes',
          queryParameters: <String, dynamic>{'limit': limit});
      final dynamic d = res.data;
      List<dynamic> list = const <dynamic>[];
      if (d is List) {
        list = d;
      } else if (d is Map<String, dynamic>) {
        list = (d['data'] ?? d['items'] ?? d['classes'] ?? const <dynamic>[]) as List<dynamic>;
      }
      return list
          .whereType<Map<String, dynamic>>()
          .map(CanteenClassRef.fromJson)
          .toList();
    } catch (_) {
      return const <CanteenClassRef>[];
    }
  }

  /// GET /students?classId=&limit=200 — liste des élèves d'une classe.
  Future<List<CanteenStudentRef>> studentsByClass(String classId,
      {int limit = 200}) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>('/students',
          queryParameters: <String, dynamic>{
            'classId': classId,
            'limit': limit,
          });
      final dynamic d = res.data;
      List<dynamic> list = const <dynamic>[];
      if (d is List) {
        list = d;
      } else if (d is Map<String, dynamic>) {
        list = (d['data'] ?? d['items'] ?? d['students'] ?? const <dynamic>[]) as List<dynamic>;
      }
      return list
          .whereType<Map<String, dynamic>>()
          .map(CanteenStudentRef.fromJson)
          .toList();
    } catch (_) {
      return const <CanteenStudentRef>[];
    }
  }

  // ── Bas niveau ──

  Future<dynamic> _get(String path, String academicYearId,
      {Map<String, dynamic> extra = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(path,
          queryParameters: <String, dynamic>{
            if (academicYearId.isNotEmpty) 'academicYearId': academicYearId,
            ...extra,
          });
      return res.data;
    } catch (_) {
      return null;
    }
  }
}
