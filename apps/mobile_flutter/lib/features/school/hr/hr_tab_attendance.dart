import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Présences » (AttendanceWorkspace web + panel
// SemainierAttendancePanel).
//   • GET   /hr/attendance?tenantId=&date=          — pointages du jour
//   • GET   /hr/attendance/statistics?tenantId=     — statistiques
//   • POST  /hr/attendance                          — pointage d'un collaborateur
//   • PUT   /hr/attendance/:id · DELETE /hr/attendance/:id
//   • POST  /hr/attendance/overtime                 — déclaration heures sup
//   • PUT   /hr/attendance/overtime/:id/process     — validation / rejet
//   • DELETE /hr/attendance/overtime/:id            — suppression heures sup
//   • GET   /hr/attendance/overtime/staff/:staffId  — historique H.sup (par staff)
//   • GET   /hr/attendance/daily-staff?date=        — semainier : effectif du jour
//   • POST  /hr/attendance/semainier-check-in       — pointage par le semainier
// Deux listes miroir web : « Historique des Présences »
// (Date | Statut | Marqué par | Heures | Notes — badge « Semainier » pour les
// pointages issus du cahier de semaine) et « Heures Supplémentaires »
// (Date | Heures | Raison | Statut | Actions).
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, ({String label, Color bg, Color fg})> kAttendanceBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PRESENT': (label: 'Présent', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'LATE': (label: 'En retard', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'ABSENT': (label: 'Absent', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'EXCUSED': (label: 'Excusé', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'LEAVE': (label: 'En congé', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'HALF_DAY': (label: 'Demi-journée', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'MISSION': (label: 'Mission', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
};

/// Puces de pointage rapide (statuts acceptés par RecordAttendanceDto).
const List<(String, String)> kQuickStatuses = <(String, String)>[
  ('PRESENT', 'Présent'),
  ('LATE', 'Retard'),
  ('ABSENT', 'Absent'),
  ('HALF_DAY', 'Demi-j.'),
  ('MISSION', 'Mission'),
];

/// Badge « Marqué par » — provenance du pointage (miroir web markedByRole).
({String label, Color bg, Color fg}) kMarkedByBadge(String? role) {
  switch ((role ?? '').toUpperCase()) {
    case 'SELF':
      return (label: 'Enseignant (auto)', bg: const Color(0xFFDCFCE7), fg: const Color(0xFF166534));
    case 'SEMINARIER':
    case 'SEMAINIER':
      return (label: 'Semainier', bg: const Color(0xFFF3E8FF), fg: const Color(0xFF6D28D9));
    default:
      return (label: 'Direction / RH', bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
  }
}

/// Rangée de présence enrichie (champs web : markedByRole, hoursWorked, notes).
class HrAttendanceRow {
  final String id;
  final String? staffId;
  final String? staffName;
  final String? date;
  final String status;
  final String? checkIn;
  final String? checkOut;
  final String? markedByRole;
  final num hoursWorked;
  final String? notes;
  final bool geoVerified;

  const HrAttendanceRow({
    required this.id,
    this.staffId,
    this.staffName,
    this.date,
    required this.status,
    this.checkIn,
    this.checkOut,
    this.markedByRole,
    required this.hoursWorked,
    this.notes,
    required this.geoVerified,
  });

  factory HrAttendanceRow.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    return HrAttendanceRow(
      id: vS(json['id']) ?? '',
      staffId: vS(staff['id'] ?? json['staffId']),
      staffName: vS(staff['fullName'] ??
          '${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'.trim()) ??
          vS(json['staffName']),
      date: vS(json['date'] ?? json['attendanceDate']),
      status: (vS(json['status']) ?? 'PRESENT').toUpperCase(),
      checkIn: vS(json['checkIn'] ?? json['checkInAt']),
      checkOut: vS(json['checkOut'] ?? json['checkOutAt']),
      markedByRole: vS(json['markedByRole']),
      hoursWorked: vN(json['hoursWorked'] ?? json['hours']),
      notes: vS(json['notes']),
      geoVerified: json['geoVerified'] == true,
    );
  }
}

/// Ligne d'heure supplémentaire (OvertimeRecord — GET overtime/staff/:id).
class HrOvertimeRow {
  final String id;
  final String? staffName;
  final String? date;
  final num hours;
  final String? notes;
  final bool? validated;

  const HrOvertimeRow({
    required this.id,
    this.staffName,
    this.date,
    required this.hours,
    this.notes,
    this.validated,
  });

  factory HrOvertimeRow.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    return HrOvertimeRow(
      id: vS(json['id']) ?? '',
      staffName: vS('${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'.trim()) ??
          vS(json['staffName']),
      date: vS(json['date']),
      hours: vN(json['hours']),
      notes: vS(json['notes'] ?? json['reason']),
      validated: json['validated'] as bool?,
    );
  }
}

/// Ligne du semainier (GET /hr/attendance/daily-staff — enseignants du jour).
class HrDailyStaffRow {
  final String? id; // attendanceId si déjà pointé
  final String staffId; // teacherId (résolution serveur)
  final String? staffName;
  final String? roleType;
  final String? status; // statut RH réel ou null
  final String markedByRole; // NONE | SELF | SEMINARIER…
  final String? checkIn;
  final String? notes;

  const HrDailyStaffRow({
    this.id,
    required this.staffId,
    this.staffName,
    this.roleType,
    this.status,
    required this.markedByRole,
    this.checkIn,
    this.notes,
  });

  factory HrDailyStaffRow.fromJson(Map<String, dynamic> json) => HrDailyStaffRow(
        id: vS(json['id']),
        staffId: vS(json['staffId'] ?? json['teacherId']) ?? '',
        staffName: vS(json['staffName'] ?? '${json['firstName'] ?? ''} ${json['lastName'] ?? ''}'.trim()),
        roleType: vS(json['roleType'] ?? json['staffRoleType']),
        status: json['status'] == null ? null : vS(json['status'])?.toUpperCase(),
        markedByRole: (vS(json['markedByRole']) ?? 'NONE').toUpperCase(),
        checkIn: vS(json['checkIn']),
        notes: vS(json['notes']),
      );

  bool get isSelfMarked => markedByRole == 'SELF';
}

// ─── API « Présences avancées » — style HrRepository (lecture silencieuse,
// écriture [ApiException] FR). Les méthodes de base (GET attendance, POST/PUT)
// restent dans HrRepository ; ce complément porte heures sup + semainier. ──
class HrAttendanceExtraApi {
  HrAttendanceExtraApi(this._dio);

  final Dio _dio;

  /// Lignes enrichies du jour (GET /hr/attendance — mêmes données que
  /// HrRepository.attendance mais avec markedByRole / hoursWorked / notes).
  Future<List<HrAttendanceRow>> enrichedRows(String tenantId, {String? date}) async {
    final dynamic data = await _getRaw('/hr/attendance',
        query: <String, dynamic>{'tenantId': tenantId, 'date': date});
    return vList(data).map(HrAttendanceRow.fromJson).toList();
  }

  /// Historique heures sup d'un personnel (GET overtime/staff/:staffId).
  Future<List<HrOvertimeRow>> overtimes(String tenantId, String staffId) async {
    final dynamic data = await _getRaw('/hr/attendance/overtime/staff/$staffId',
        query: <String, dynamic>{'tenantId': tenantId});
    return vList(data).map(HrOvertimeRow.fromJson).toList();
  }

  /// Déclaration d'heures supplémentaires (POST /hr/attendance/overtime).
  Future<Map<String, dynamic>?> declareOvertime(
    String tenantId,
    String staffId, {
    required String date,
    required num hours,
    required String reason,
    String? academicYearId,
  }) =>
      _write('POST', '/hr/attendance/overtime', <String, dynamic>{
        'staffId': staffId,
        'date': date,
        'hours': hours,
        'reason': reason,
        if (academicYearId != null && academicYearId.isNotEmpty)
          'academicYearId': academicYearId,
      }, <String, dynamic>{'tenantId': tenantId});

  /// Validation / rejet (PUT overtime/:id/process — action VALIDATE|REJECT).
  Future<Map<String, dynamic>?> processOvertime(String id,
      {required String action}) =>
      _write('PUT', '/hr/attendance/overtime/$id/process',
          <String, dynamic>{'action': action});

  /// Suppression d'une déclaration (DELETE overtime/:id).
  Future<Map<String, dynamic>?> deleteOvertime(String id) =>
      _write('DELETE', '/hr/attendance/overtime/$id');

  /// Suppression d'un pointage (DELETE /hr/attendance/:id).
  Future<Map<String, dynamic>?> deleteAttendance(String id) =>
      _write('DELETE', '/hr/attendance/$id');

  /// Effectif du jour pour le semainier (GET /hr/attendance/daily-staff).
  Future<List<HrDailyStaffRow>> dailyStaff(String tenantId, String date) async {
    final dynamic data = await _getRaw('/hr/attendance/daily-staff',
        query: <String, dynamic>{'tenantId': tenantId, 'date': date});
    return vList(data).map(HrDailyStaffRow.fromJson).toList();
  }

  /// Pointage par le semainier (POST /hr/attendance/semainier-check-in —
  /// le serveur refuse si auto-pointage SELF déjà enregistré).
  Future<Map<String, dynamic>?> semainierCheckIn(
    String tenantId,
    String staffId,
    String date, {
    required String status,
    String? notes,
  }) =>
      _write('POST', '/hr/attendance/semainier-check-in', <String, dynamic>{
        'staffId': staffId,
        'date': date,
        'status': status,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
      }, <String, dynamic>{'tenantId': tenantId});

  // ── Helpers privés ──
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

// ─── Helpers JSON (préfixe v — sans collision avec hr_repository.dart) ───────
String? vS(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num vN(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

List<Map<String, dynamic>> vList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

class HrAttendanceTab extends ConsumerStatefulWidget {
  const HrAttendanceTab({super.key});

  @override
  ConsumerState<HrAttendanceTab> createState() => _HrAttendanceTabState();
}

class _HrAttendanceTabState extends ConsumerState<HrAttendanceTab> {
  HrRepository? _repo;
  HrAttendanceExtraApi? _extra;
  bool _loading = true;
  bool _busy = false;
  List<HrAttendanceRow> _rows = const <HrAttendanceRow>[];
  List<HrStaff> _staff = const <HrStaff>[];
  List<HrDailyStaffRow> _dailyStaff = const <HrDailyStaffRow>[];
  List<HrOvertimeRow> _overtimes = const <HrOvertimeRow>[];
  String? _overtimeStaffId;
  Map<String, dynamic>? _stats;
  String _date = DateTime.now().toIso8601String().substring(0, 10);

  // ⭐ Séparation par niveau (miroir web level-separation.tsx) — Maternelle &
  //    Primaire vs Secondaire. Chargé une fois, non bloquant. L'effectif du
  //    jour (_staff) est catégorisé directement via hrStaffCategoryOf.
  bool _levelsEnabled = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  HrAttendanceExtraApi get _extraApi {
    _extra ??= HrAttendanceExtraApi(ref.read(apiClientProvider).dio);
    return _extra!;
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      final List<HrAttendanceRow> rows =
          await _extraApi.enrichedRows(tenantId, date: _date);
      final List<HrStaff> staff = await _repo!.staff(tenantId, status: 'ACTIVE');
      final Map<String, dynamic>? stats =
          await _repo!.attendanceStatistics(tenantId);
      // Semainier : effectif du jour (lecture silencieuse).
      final List<HrDailyStaffRow> daily =
          await _extraApi.dailyStaff(tenantId, _date);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _staff = staff;
        _stats = stats;
        _dailyStaff = daily;
        _loading = false;
      });
      // ⭐ Séparation par niveau (miroir web level-separation.tsx) — non
      //    bloquant ; ne touche pas au chargement existant.
      hrLoadEnabledLevelCodes(ref.read(apiClientProvider).dio).then((List<String> codes) {
        if (!mounted) return;
        setState(() => _levelsEnabled = hrSecondaryLevelEnabled(codes));
      });
      if (_overtimeStaffId != null) await _loadOvertimes();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadOvertimes() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || _overtimeStaffId == null) return;
    try {
      final List<HrOvertimeRow> rows =
          await _extraApi.overtimes(tenantId, _overtimeStaffId!);
      if (!mounted) return;
      setState(() => _overtimes = rows);
    } catch (_) {
      if (mounted) setState(() => _overtimes = const <HrOvertimeRow>[]);
    }
  }

  int _countStatus(String status) => _rows
      .where((HrAttendanceRow r) => r.status.toUpperCase() == status)
      .length;

  /// Sections « Personnel Maternelle / Primaire » puis « Personnel du
  /// Secondaire » — en-tête omis si le groupe est vide ; les tuiles restent
  /// strictement identiques au rendu plat (miroir web level-separation.tsx).
  List<Widget> _levelSplitSections<T>(
    List<T> items,
    HrLevelCategory Function(T item) categoryOf,
    Widget Function(T item, int index) tileOf,
  ) {
    final ({List<T> maternelPrimaire, List<T> secondaire}) group =
        hrSplitByLevel<T>(items, categoryOf);
    return <Widget>[
      if (group.maternelPrimaire.isNotEmpty) ...<Widget>[
        HrLevelSectionHeader(
          category: HrLevelCategory.maternelPrimaire,
          count: group.maternelPrimaire.length,
        ),
        for (int i = 0; i < group.maternelPrimaire.length; i++)
          tileOf(group.maternelPrimaire[i], i),
      ],
      if (group.secondaire.isNotEmpty) ...<Widget>[
        HrLevelSectionHeader(
          category: HrLevelCategory.secondaire,
          count: group.secondaire.length,
        ),
        for (int i = 0; i < group.secondaire.length; i++)
          tileOf(group.secondaire[i], i),
      ],
    ];
  }

  // Appariement fiable par staffId (avec repli par nom si absent).
  Map<String, HrAttendanceRow> _rowsByStaff() {
    final Map<String, HrAttendanceRow> map = <String, HrAttendanceRow>{};
    final Map<String, HrAttendanceRow> byName = <String, HrAttendanceRow>{};
    for (final HrAttendanceRow r in _rows) {
      if (r.staffId != null) map[r.staffId!] = r;
      if (r.staffName != null) byName[r.staffName!] = r;
    }
    for (final HrStaff s in _staff) {
      if (!map.containsKey(s.id) && byName.containsKey(s.fullName)) {
        map[s.id] = byName[s.fullName]!;
      }
    }
    return map;
  }

  // ── Pointage : création (POST) ou correction (PUT) ──
  Future<void> _mark(HrStaff staff, String status, HrAttendanceRow? existing) async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || _repo == null) return;
    // ⭐ 2026-12-12 — FINI l'heure fictive 08:00 : pour un pointage de
    //    présence (PRESENT/LATE/HALF_DAY), la direction renseigne l'HEURE
    //    D'ARRIVÉE RÉELLE (sélecteur, défaut = maintenant). Un enseignant
    //    absent ne peut plus se retrouver « présent à 08:00 » par défaut.
    String? checkInIso;
    if (existing == null &&
        (status == 'PRESENT' || status == 'LATE' || status == 'HALF_DAY')) {
      final TimeOfDay nowTime = TimeOfDay.now();
      final TimeOfDay? picked = await showTimePicker(
        context: context,
        initialTime: nowTime,
        helpText: 'Heure d\u2019arrivée de ${staff.firstName}',
        builder: (BuildContext ctx, Widget? child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
      );
      if (picked == null || !mounted) return; // annulé → aucun pointage
      final DateTime day = DateTime.parse(_date);
      final DateTime marked =
          DateTime(day.year, day.month, day.day, picked.hour, picked.minute);
      if (marked.isAfter(DateTime.now())) {
        hrToast(context,
            'Heure d\u2019arrivée dans le futur — renseignez l\u2019heure réelle.',
            error: true);
        return;
      }
      checkInIso = marked.toIso8601String();
    }
    setState(() => _busy = true);
    try {
      if (existing != null) {
        await _repo!.updateAttendance(
          existing.id,
          <String, dynamic>{'status': status},
        );
      } else {
        await _repo!.recordAttendance(<String, dynamic>{
          'staffId': staff.id,
          'date': _date,
          if (checkInIso != null) 'checkIn': checkInIso,
          'status': status,
          'academicYearId': hrAcademicYearId(ref),
        });
      }
      if (mounted) {
        hrToast(context,
            '${staff.fullName} — ${kQuickStatuses.firstWhere(((String, String) e) => e.$1 == status).$2} enregistré.');
      }
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Erreur lors du pointage.', error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Suppression d'un pointage (DELETE /hr/attendance/:id) ──
  Future<void> _deleteRow(HrAttendanceRow row) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Supprimer le pointage',
      message:
          'Le pointage de ${row.staffName ?? 'ce collaborateur'} du ${hrDate(row.date)} '
          'sera définitivement supprimé.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _extraApi.deleteAttendance(row.id);
      if (mounted) hrToast(context, 'Pointage supprimé.');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la suppression.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Semainier : pointage hebdo (POST semainier-check-in) ──
  Future<void> _semainierMark(HrDailyStaffRow row, String status) async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null) return;
    if (row.isSelfMarked) {
      hrToast(context, 'Auto-pointage déjà enregistré — le semainier ne peut pas le modifier.',
          error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _extraApi.semainierCheckIn(tenantId, row.staffId, _date, status: status);
      if (mounted) {
        hrToast(context,
            '${row.staffName ?? 'Enseignant'} marqué(e) « ${kQuickStatuses.firstWhere(((String, String) e) => e.$1 == status, orElse: () => (status, status)).$2} » par le semainier.');
      }
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors du pointage semainier.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Heures sup : déclaration ──
  Future<void> _declareOvertime() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || _staff.isEmpty) {
      hrToast(context, 'Aucun collaborateur actif pour déclarer des heures.', error: true);
      return;
    }
    await hrShowSheet(
      context,
      builder: (_) => _OvertimeFormSheet(
        staffList: _staff,
        initialStaffId: _overtimeStaffId,
        onSubmit: (String staffId, String date, num hours, String reason) async {
          await _extraApi.declareOvertime(
            tenantId,
            staffId,
            date: DateTime.parse(date).toIso8601String(),
            hours: hours,
            reason: reason,
            academicYearId: hrAcademicYearId(ref),
          );
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Heures supplémentaires enregistrées avec succès.');
          setState(() => _overtimeStaffId = staffId);
          await _load();
        },
      ),
    );
  }

  // ── Heures sup : validation / rejet / suppression ──
  Future<void> _processOvertime(HrOvertimeRow ot, String action) async {
    setState(() => _busy = true);
    try {
      await _extraApi.processOvertime(ot.id, action: action);
      if (mounted) {
        hrToast(context,
            action == 'VALIDATE' ? 'Heures supplémentaires validées' : 'Heures supplémentaires rejetées');
      }
      await _loadOvertimes();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors du traitement.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteOvertime(HrOvertimeRow ot) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Supprimer la déclaration',
      message: 'La déclaration de ${ot.hours.toStringAsFixed(0)} h du ${hrDate(ot.date)} '
          'sera définitivement supprimée.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _extraApi.deleteOvertime(ot.id);
      if (mounted) hrToast(context, 'Heures supplémentaires supprimées.');
      await _loadOvertimes();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la suppression.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_date) ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      builder: (BuildContext c, Widget? child) => Theme(
        data: Theme.of(c).copyWith(
          colorScheme: Theme.of(c).colorScheme.copyWith(primary: HelmPalette.navySite),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() => _date = picked.toIso8601String().substring(0, 10));
      _load();
    }
  }

  num get _totalValidatedHours => _overtimes
      .where((HrOvertimeRow o) => o.validated == true)
      .fold<num>(0, (num acc, HrOvertimeRow o) => acc + o.hours);

  num get _totalPendingHours => _overtimes
      .where((HrOvertimeRow o) => o.validated != true)
      .fold<num>(0, (num acc, HrOvertimeRow o) => acc + o.hours);

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final Map<String, HrAttendanceRow> byStaff = _rowsByStaff();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Sélecteur de date ──
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.calendar_today_outlined,
                            size: 15, color: HelmPalette.navySite),
                        const SizedBox(width: 8),
                        Text(
                          'Journée du ${hrDate(_date)}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: HelmPalette.navySite.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    onTap: _pickDate,
                    borderRadius: BorderRadius.circular(12),
                    child: const Padding(
                      padding: EdgeInsets.all(10),
                      child: Icon(Icons.edit_calendar_outlined,
                          size: 17, color: HelmPalette.navySite),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // ── Statistiques du jour ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Présents',
                  value: '${_countStatus('PRESENT')}',
                  icon: Icons.check_circle_outline,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Retards',
                  value: '${_countStatus('LATE')}',
                  icon: Icons.schedule,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Absents',
                  value: '${_countStatus('ABSENT')}',
                  icon: Icons.person_off_outlined,
                  bg: const Color(0xFFFFF1F2),
                  fg: const Color(0xFFBE123C),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Pointage du jour (par collaborateur) ──
          HrSectionHeader(
            title: 'Pointage du jour',
            trailing: Text(
              _busy ? 'Enregistrement…' : '${_staff.length} actif(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_staff.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun collaborateur actif — créez les fiches du personnel '
                  'dans l\'onglet Collaborateurs.',
              icon: Icons.people_outline,
            )
          else if (_levelsEnabled)
            ..._levelSplitSections<HrStaff>(
              _staff,
              (HrStaff s) => hrStaffCategoryOf(s),
              (HrStaff s, int i) => FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _MarkingTile(
                  staff: s,
                  existing: byStaff[s.id],
                  busy: _busy,
                  onMark: (String status) =>
                      _mark(s, status, byStaff[s.id]),
                ),
              ),
            )
          else
            for (int i = 0; i < _staff.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _MarkingTile(
                  staff: _staff[i],
                  existing: byStaff[_staff[i].id],
                  busy: _busy,
                  onMark: (String status) =>
                      _mark(_staff[i], status, byStaff[_staff[i].id]),
                ),
              ),

          const SizedBox(height: 14),

          // ── Semainier hebdomadaire (cahier de semaine — panel web) ──
          HrSectionHeader(
            title: 'Semainier — effectif du jour',
            trailing: Text(
              '${_dailyStaff.length} enseignant(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_dailyStaff.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun enseignant actif dans le cahier de semaine pour cette date — '
                  'les enseignants de la table « teachers » apparaissent ici pour le '
                  'pointage du semainier.',
              icon: Icons.menu_book_outlined,
            )
          else
            for (int i = 0; i < _dailyStaff.length && i < 30; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 30) % 300),
                child: _SemainierTile(
                  row: _dailyStaff[i],
                  busy: _busy,
                  onMark: (String status) => _semainierMark(_dailyStaff[i], status),
                ),
              ),

          const SizedBox(height: 14),

          // ── Historique des présences (Date|Statut|Marqué par|Heures|Notes) ──
          HrSectionHeader(
            title: 'Historique des présences',
            trailing: Text(
              '${_rows.length} entrée(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_rows.isEmpty)
            const HrEmptyState(
              message: 'Aucun pointage pour cette journée — marquez la présence '
                  'ci-dessus (pointage manuel) ; les pointages géolocalisés du '
                  'portail « Ma Présence » et le cahier du semainier apparaissent aussi ici.',
              icon: Icons.fact_check_outlined,
            )
          else
            for (int i = 0; i < _rows.length && i < 50; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 30) % 300),
                child: _AttendanceTile(
                  _rows[i],
                  onDelete: _busy ? null : () => _deleteRow(_rows[i]),
                ),
              ),

          const SizedBox(height: 14),

          // ── Heures supplémentaires (déclaration + traitement) ──
          HrSectionHeader(title: 'Heures supplémentaires'),
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: GradientButton(
                    label: 'Déclarer les heures',
                    icon: Icons.add_alarm_outlined,
                    height: 44,
                    onPressed: _busy ? () {} : _declareOvertime,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _overtimeStaffId,
                        isExpanded: true,
                        hint: const Text('Personnel…',
                            style: TextStyle(fontSize: 11, color: HelmPalette.graphite500)),
                        icon: const Icon(Icons.expand_more,
                            size: 16, color: HelmPalette.graphite500),
                        dropdownColor: Colors.white,
                        style: const TextStyle(
                            fontSize: 11.5, color: HelmPalette.graphite900),
                        items: <DropdownMenuItem<String>>[
                          for (final HrStaff s in _staff.take(60))
                            DropdownMenuItem<String>(
                              value: s.id,
                              child: Text(s.fullName.isEmpty ? 'Collaborateur' : s.fullName,
                                  overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: (String? v) {
                          setState(() => _overtimeStaffId = v);
                          _loadOvertimes();
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Heures validées',
                  value: '${_totalValidatedHours.toStringAsFixed(0)} h',
                  icon: Icons.task_alt_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Heures en attente',
                  value: '${_totalPendingHours.toStringAsFixed(0)} h',
                  icon: Icons.hourglass_top_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_overtimeStaffId == null)
            const HrEmptyState(
              message:
                  'Sélectionnez un collaborateur ci-dessus pour afficher et traiter '
                  'ses heures supplémentaires (Date | Heures | Raison | Statut | Actions).',
              icon: Icons.add_alarm_outlined,
            )
          else if (_overtimes.isEmpty)
            const HrEmptyState(
              message: 'Aucune heure supplémentaire déclarée pour ce collaborateur.',
              icon: Icons.add_alarm_outlined,
            )
          else
            for (int i = 0; i < _overtimes.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 30) % 300),
                child: _OvertimeTile(
                  ot: _overtimes[i],
                  busy: _busy,
                  onValidate: () => _processOvertime(_overtimes[i], 'VALIDATE'),
                  onReject: () => _processOvertime(_overtimes[i], 'REJECT'),
                  onDelete: () => _deleteOvertime(_overtimes[i]),
                ),
              ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile de pointage rapide — statut actuel + puces de marquage.
// ─────────────────────────────────────────────────────────────────────────────
class _MarkingTile extends StatelessWidget {
  const _MarkingTile({
    required this.staff,
    required this.existing,
    required this.busy,
    required this.onMark,
  });

  final HrStaff staff;
  final HrAttendanceRow? existing;
  final bool busy;
  final ValueChanged<String> onMark;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg})? badge = existing == null
        ? null
        : (kAttendanceBadges[existing!.status] ??
            (label: existing!.status,
                bg: kPayrollStatusBadges['DRAFT']!.bg,
                fg: kPayrollStatusBadges['DRAFT']!.fg));
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: badge == null
              ? HelmPalette.borderLight
              : badge.bg.withValues(alpha: 0.7),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: HelmPalette.navySite.withValues(alpha: 0.07),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.person_outline,
                    size: 13.5, color: HelmPalette.navySite),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  staff.fullName.isEmpty ? 'Collaborateur' : staff.fullName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              if (badge != null)
                HrStatusBadge(label: badge.label, bg: badge.bg, fg: badge.fg)
              else
                const Text(
                  'Non pointé',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite500,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 30,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: kQuickStatuses.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (BuildContext context, int i) {
                final (String status, String label) = kQuickStatuses[i];
                final bool active =
                    existing != null && existing!.status == status;
                return Material(
                  color: active
                      ? HelmPalette.navySite
                      : HelmPalette.navySite.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(15),
                  child: InkWell(
                    onTap: busy ? null : () => onMark(status),
                    borderRadius: BorderRadius.circular(15),
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          color: active
                              ? HelmPalette.navySite
                              : HelmPalette.borderLight,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: active
                                ? Colors.white
                                : HelmPalette.graphite700,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile semainier — enseignant du jour + pointage (mutual exclusion SELF).
// ─────────────────────────────────────────────────────────────────────────────
class _SemainierTile extends StatelessWidget {
  const _SemainierTile({required this.row, required this.busy, required this.onMark});

  final HrDailyStaffRow row;
  final bool busy;
  final ValueChanged<String> onMark;

  @override
  Widget build(BuildContext context) {
    final bool locked = row.isSelfMarked;
    final ({String label, Color bg, Color fg})? badge =
        row.status == null ? null : kAttendanceBadges[row.status];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: HelmPalette.navySite.withValues(alpha: 0.07),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.menu_book_outlined,
                    size: 13, color: HelmPalette.navySite),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  row.staffName ?? 'Enseignant',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              // Badge « Semainier » si le pointage provient du cahier de semaine.
              if (row.markedByRole == 'SEMINARIER' || row.markedByRole == 'SEMAINIER')
                const HrStatusBadge(
                    label: 'Semainier',
                    bg: Color(0xFFF3E8FF),
                    fg: Color(0xFF6D28D9))
              else if (locked)
                const HrStatusBadge(
                    label: 'Auto-pointé',
                    bg: Color(0xFFDCFCE7),
                    fg: Color(0xFF166534)),
              if (badge != null) ...<Widget>[
                const SizedBox(width: 4),
                HrStatusBadge(label: badge.label, bg: badge.bg, fg: badge.fg),
              ],
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 30,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: kQuickStatuses.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (BuildContext context, int i) {
                final (String status, String label) = kQuickStatuses[i];
                final bool active = row.status == status;
                return Material(
                  color: active
                      ? HelmPalette.navySite
                      : HelmPalette.navySite.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(15),
                  child: InkWell(
                    onTap: busy || locked ? null : () => onMark(status),
                    borderRadius: BorderRadius.circular(15),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          color: active
                              ? HelmPalette.navySite
                              : HelmPalette.borderLight,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: active ? Colors.white : HelmPalette.graphite700,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile d'historique (Date | Statut | Marqué par | Heures | Notes) + deletion.
// ─────────────────────────────────────────────────────────────────────────────
class _AttendanceTile extends StatelessWidget {
  const _AttendanceTile(this.row, {this.onDelete});

  final HrAttendanceRow row;
  final VoidCallback? onDelete;

  String _fmtTime(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    if (iso.length >= 16) return iso.substring(11, 16);
    return iso;
  }

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg}) markedBy =
        kMarkedByBadge(row.markedByRole);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.07),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.person_pin_circle_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  row.staffName ?? 'Collaborateur',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${hrDate(row.date)} · arrivée ${_fmtTime(row.checkIn)} · départ ${_fmtTime(row.checkOut)}'
                  '${row.geoVerified ? ' · GPS ✓' : ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    // « Marqué par » — provenance (SELF / Semainier / RH).
                    HrStatusBadge(label: markedBy.label, bg: markedBy.bg, fg: markedBy.fg),
                    Text(
                      '${row.hoursWorked.toStringAsFixed(0)} h',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite700,
                      ),
                    ),
                    if (row.notes != null && row.notes!.isNotEmpty)
                      Flexible(
                        child: Text(
                          row.notes!,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 9.5, color: HelmPalette.graphite500),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              hrBadge(kAttendanceBadges, row.status),
              if (onDelete != null) ...<Widget>[
                const SizedBox(height: 6),
                GestureDetector(
                  onTap: onDelete,
                  child: const Icon(Icons.delete_outline,
                      size: 15, color: HelmPalette.crimson600),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile heures supplémentaires (Date | Heures | Raison | Statut | Actions).
// ─────────────────────────────────────────────────────────────────────────────
class _OvertimeTile extends StatelessWidget {
  const _OvertimeTile({
    required this.ot,
    required this.busy,
    required this.onValidate,
    required this.onReject,
    required this.onDelete,
  });

  final HrOvertimeRow ot;
  final bool busy;
  final VoidCallback onValidate;
  final VoidCallback onReject;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final bool validated = ot.validated == true;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.add_alarm_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      hrDate(ot.date),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEDE9FE),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${ot.hours.toStringAsFixed(0)} h',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF6D28D9),
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  ot.notes ?? '-',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              // Statut : Validée / En attente (validated bool — web).
              HrStatusBadge(
                label: validated ? 'Validée' : 'En attente',
                bg: validated ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
                fg: validated ? const Color(0xFF166534) : const Color(0xFF92400E),
              ),
              if (!validated) ...<Widget>[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  children: <Widget>[
                    GestureDetector(
                      onTap: busy ? null : onValidate,
                      child: const Icon(Icons.check_circle_outline,
                          size: 16, color: Color(0xFF059669)),
                    ),
                    GestureDetector(
                      onTap: busy ? null : onReject,
                      child: const Icon(Icons.cancel_outlined,
                          size: 16, color: Color(0xFFE11D48)),
                    ),
                    GestureDetector(
                      onTap: busy ? null : onDelete,
                      child: const Icon(Icons.delete_outline,
                          size: 16, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « déclaration d'heures supplémentaires » (POST overtime).
// ─────────────────────────────────────────────────────────────────────────────
class _OvertimeFormSheet extends StatefulWidget {
  const _OvertimeFormSheet({
    required this.staffList,
    required this.initialStaffId,
    required this.onSubmit,
  });

  final List<HrStaff> staffList;
  final String? initialStaffId;
  final Future<void> Function(String staffId, String date, num hours, String reason) onSubmit;

  @override
  State<_OvertimeFormSheet> createState() => _OvertimeFormSheetState();
}

class _OvertimeFormSheetState extends State<_OvertimeFormSheet> {
  late String? _staffId = widget.initialStaffId;
  final TextEditingController _date = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  final TextEditingController _hours = TextEditingController(text: '2');
  final TextEditingController _reason = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_staffId == null) {
      setState(() => _error = 'Sélectionnez le collaborateur concerné.');
      return;
    }
    final num? hours = num.tryParse(_hours.text.replaceAll(',', '.'));
    if (hours == null || hours <= 0) {
      setState(() => _error = 'Indiquez le nombre d\u2019heures (> 0).');
      return;
    }
    if (_date.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez la date des heures supplémentaires.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
          _staffId!, _date.text.trim(), hours, _reason.text.trim());
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur : enregistrement des heures supplémentaires impossible.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Déclarer les heures supplémentaires',
      subtitle: 'Le motif et le volume sont tracés — validation par la direction',
      submitLabel: 'Déclarer les heures',
      submitIcon: Icons.add_alarm_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrSelectField(
          label: 'Collaborateur',
          value: _staffId,
          options: <(String, String)>[
            for (final HrStaff s in widget.staffList.take(60))
              (
                s.id,
                s.fullName.isEmpty ? 'Collaborateur' : s.fullName
              ),
          ],
          onChanged: (String? v) => setState(() => _staffId = v),
        ),
        HrDateField(label: 'Date', controller: _date),
        HrField(
          label: 'Nombre d\u2019heures',
          controller: _hours,
          keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
        ),
        HrField(
          label: 'Raison / motif',
          controller: _reason,
          maxLines: 2,
          hint: 'Ex. : soutien CM2, préparation rentrée…',
        ),
      ],
    );
  }
}
