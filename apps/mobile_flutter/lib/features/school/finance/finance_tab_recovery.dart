import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Recouvrement » du module Finances & Économat — réplique 1:1 du
// web RecoveryRemindersContent.tsx (composant monté sur l'onglet « recovery »
// de FinanceModulePage.tsx).
//
// Endpoints NestJS identiques au web (routes BFF `/api/*` = proxy pur) :
//  • GET  /finance/recovery-reminders?academicYearId=
//  • POST /finance/recovery-reminders/manual
//         {studentAccountId, level, channel:'SMS'}
//  • POST /finance/recovery-reminders/run-nightly
//  • GET  /finance/student-accounts?academicYearId=
//         (sélecteur « compte élève » du rappel manuel — soldes > 0)
//  • GET  /academic-years  (label « Année : … »)
// ═══════════════════════════════════════════════════════════════════════════

final NumberFormat _kMoney = NumberFormat.decimalPattern('fr');
final DateFormat _kDateFmt = DateFormat('dd/MM/yyyy');

String _fmtMoney(num? v) => '${_kMoney.format(v ?? 0)} F CFA';

String _fmtDate(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  return d == null ? '' : _kDateFmt.format(d);
}

Map<String, dynamic> _m(dynamic v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};
List<dynamic> _l(dynamic v) => v is List ? v : const <dynamic>[];
String _s(dynamic v) => v == null ? '' : v.toString();
double _d(dynamic v) =>
    v is num ? v.toDouble() : (double.tryParse('$v') ?? 0);
int _i(dynamic v) => v is num ? v.toInt() : (int.tryParse('$v') ?? 0);

/// Badges de niveau — variantes exactes du web (levelBadge) :
/// FINAL_NOTICE → destructive (bg-red-600/text-white),
/// URGENT → default (bg-blue-600/text-white),
/// sinon secondary (bg-gray-200/text-gray-900).
const Map<String, ({Color bg, Color fg})> _kLevelColors =
    <String, ({Color bg, Color fg})>{
  'WARNING': (bg: Color(0xFFE5E7EB), fg: Color(0xFF111827)),
  'URGENT': (bg: Color(0xFF2563EB), fg: Colors.white),
  'FINAL_NOTICE': (bg: Color(0xFFDC2626), fg: Colors.white),
};

// ═══════════════════════════════════════════════════════════════════════════
// Widget public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceRecoveryTab extends ConsumerStatefulWidget {
  const FinanceRecoveryTab({super.key});

  @override
  ConsumerState<FinanceRecoveryTab> createState() =>
      _FinanceRecoveryTabState();
}

class _FinanceRecoveryTabState extends ConsumerState<FinanceRecoveryTab> {
  final _RecoveryRepo _repo = _RecoveryRepo(null);

  bool _loading = true;
  String? _error;
  String _yearId = '';
  String _yearLabel = '';
  List<_Reminder> _reminders = const <_Reminder>[];
  List<_RecoveryAccount> _accounts = const <_RecoveryAccount>[];
  bool _runNightlyLoading = false;

  @override
  void initState() {
    super.initState();
    _repo.attach(ref.read(apiClientProvider).dio);
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final String? tenantYear =
        ref.read(authControllerProvider).tenant?.academicYearId;
    String year = (tenantYear != null && tenantYear.isNotEmpty) ? tenantYear : '';
    if (year.isEmpty) year = await _repo.activeYearId() ?? '';
    if (!mounted) return;
    setState(() => _yearId = year);
    _loadYearLabel();
    _load();
    _loadAccounts();
  }

  /// « Année : {label} » — libellé de l'année active (comme le web).
  Future<void> _loadYearLabel() async {
    final List<_YearOpt> years = await _repo.years();
    String label = '';
    for (_YearOpt y in years) {
      if (y.id == _yearId) {
        label = y.name;
        break;
      }
    }
    if (label.isEmpty) label = await _repo.currentYearName() ?? '';
    if (!mounted) return;
    setState(() => _yearLabel = label);
  }

  Future<void> _load() async {
    if (_yearId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'Aucune année académique active — veuillez sélectionner une année scolaire.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final List<_Reminder>? reminders =
        await _repo.reminders(_yearId);
    if (!mounted) return;
    if (reminders == null) {
      setState(() {
        _loading = false;
        _error = 'Impossible de charger les relances.';
      });
      return;
    }
    setState(() {
      _loading = false;
      _reminders = reminders;
    });
  }

  /// Comptes élèves pour le rappel manuel (échec silencieux, comme le web).
  Future<void> _loadAccounts() async {
    final List<_RecoveryAccount>? accounts = await _repo.accounts(_yearId);
    if (!mounted) return;
    setState(() => _accounts = accounts ?? const <_RecoveryAccount>[]);
  }

  void _toast(String title, {String? desc, bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(desc == null || desc.isEmpty ? title : '$title\n$desc',
            style: const TextStyle(fontSize: 12.5, height: 1.35)),
        backgroundColor:
            error ? HelmPalette.crimson600 : HelmPalette.graphite900,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ── Actions (identiques au web) ─────────────────────────────────────────

  void _openManualReminder() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _ManualReminderSheet(
        repo: _repo,
        yearId: _yearId,
        accounts: _accounts
            .where((_RecoveryAccount a) => a.balance > 0)
            .toList(),
        onSent: () {
          Navigator.of(ctx).pop();
          _toast('Rappel envoyé',
              desc: 'La relance a été envoyée avec succès.');
          _load();
        },
      ),
    );
  }

  Future<void> _runNightly() async {
    setState(() => _runNightlyLoading = true);
    try {
      final Map<String, dynamic> data = await _repo.runNightly();
      final int processed = _i(data['processed']);
      final int created = _l(data['created']).length;
      _toast('Détection terminée',
          desc:
              '$processed comptes traités, $created rappels créés.');
      _load();
    } catch (e) {
      _toast('Erreur',
          desc: e is _ApiError ? e.message : 'Erreur lors du traitement',
          error: true);
    }
    if (mounted) setState(() => _runNightlyLoading = false);
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Build
  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    if (_loading && _reminders.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: ShimmerBox(width: double.infinity, height: 64, radius: 14),
            ),
        ],
      );
    }
    if (_error != null && _reminders.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: () async {
        await _load();
        _loadAccounts();
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const Text(
            'Relances automatiques (WARNING J+3, URGENT J+7, FINAL_NOTICE J+15) et blocage selon seuil.',
            style: TextStyle(
                fontSize: 12.5, color: Color(0xFF475569)),
          ),
          const SizedBox(height: 10),
          FadeSlideIn(
            child: HelmCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: GradientButton(
                          label: 'Envoyer rappel manuel',
                          icon: Icons.send_outlined,
                          height: 44,
                          onPressed: _openManualReminder,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: GradientButton(
                          label: _runNightlyLoading
                              ? 'Traitement...'
                              : 'Lancer détection',
                          icon: Icons.play_arrow,
                          loading: _runNightlyLoading,
                          onPressed:
                              _runNightlyLoading ? null : () => _runNightly(),
                          gradient: const LinearGradient(
                            colors: <Color>[
                              Color(0xFF334155),
                              Color(0xFF475569)
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      const Text('Année : ',
                          style: TextStyle(
                              fontSize: 12.5, color: Color(0xFF4B5563))),
                      Expanded(
                        child: Text(
                          _yearLabel.isEmpty ? '—' : _yearLabel,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF334155)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // ── Tableau des relances ──
          if (_reminders.isEmpty)
            HelmCard(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: <Widget>[
                  const Icon(Icons.notifications_off_outlined,
                      size: 34, color: Color(0xFFCBD5E1)),
                  const SizedBox(height: 10),
                  const Text(
                    'Aucune relance envoyée.',
                    style: TextStyle(
                        fontSize: 13, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            )
          else
            ..._reminders.asMap().entries.map(
                  (MapEntry<int, _Reminder> e) => FadeSlideIn(
                    delay: Duration(milliseconds: 30 * (e.key % 6)),
                    child: _ReminderCard(reminder: e.value),
                  ),
                ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte relance — colonnes web (Élève, Solde dû, Niveau, Canal, Date)
// ═══════════════════════════════════════════════════════════════════════════
class _ReminderCard extends StatelessWidget {
  const _ReminderCard({required this.reminder});

  final _Reminder reminder;

  @override
  Widget build(BuildContext context) {
    final ({Color bg, Color fg}) level =
        _kLevelColors[reminder.reminderLevel] ??
            (bg: const Color(0xFFE5E7EB), fg: const Color(0xFF111827));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: HelmCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    reminder.studentName.isEmpty
                        ? reminder.studentAccountId
                        : reminder.studentName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A)),
                  ),
                ),
                Text(
                  _fmtMoney(reminder.amountDue),
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                // Badge niveau (variante exacte du web).
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: level.bg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    reminder.reminderLevel.isEmpty
                        ? '—'
                        : reminder.reminderLevel,
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: level.fg),
                  ),
                ),
                const SizedBox(width: 6),
                // Badge canal (outline).
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0xFFD1D5DB)),
                  ),
                  child: Text(
                    reminder.sentVia.isEmpty ? '—' : reminder.sentVia,
                    style: const TextStyle(
                        fontSize: 10, color: Color(0xFF111827)),
                  ),
                ),
                const Spacer(),
                Text(
                  _fmtDate(reminder.sentAt).isEmpty
                      ? '—'
                      : _fmtDate(reminder.sentAt),
                  style: const TextStyle(
                      fontSize: 11.5, color: Color(0xFF4B5563)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Feuille « Rappel manuel » — champs exacts du modal web
// ═══════════════════════════════════════════════════════════════════════════
class _ManualReminderSheet extends ConsumerStatefulWidget {
  const _ManualReminderSheet({
    required this.repo,
    required this.yearId,
    required this.accounts,
    required this.onSent,
  });

  final _RecoveryRepo repo;
  final String yearId;
  final List<_RecoveryAccount> accounts;
  final VoidCallback onSent;

  @override
  ConsumerState<_ManualReminderSheet> createState() =>
      _ManualReminderSheetState();
}

class _ManualReminderSheetState extends ConsumerState<_ManualReminderSheet> {
  String _accountId = '';
  String _level = 'WARNING';
  bool _loading = false;
  String? _error;

  Future<void> _send() async {
    if (_accountId.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.repo.sendManualReminder(
        studentAccountId: _accountId,
        level: _level,
      );
      if (!mounted) return;
      widget.onSent();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is _ApiError ? e.message : _ApiError.messageOf(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: padBottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.62,
        maxChildSize: 0.9,
        minChildSize: 0.4,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Color(0xFFF7F9FC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            ),
            child: ListView(
              controller: sc,
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const Text('Rappel manuel',
                    style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900)),
                const SizedBox(height: 12),
                _FieldLabel('Compte élève'),
                _DropdownField(
                  label: '',
                  value: _accountId,
                  items: <MapEntry<String, String>>[
                    const MapEntry<String, String>('Sélectionner', ''),
                    for (_RecoveryAccount a in widget.accounts)
                      MapEntry<String, String>(
                        '${a.name} — ${_fmtMoney(a.balance)}',
                        a.id,
                      ),
                  ],
                  onChanged: (String v) => setState(() => _accountId = v),
                ),
                const SizedBox(height: 10),
                _FieldLabel('Niveau'),
                _DropdownField(
                  label: '',
                  value: _level,
                  items: const <MapEntry<String, String>>[
                    MapEntry<String, String>('WARNING', 'WARNING'),
                    MapEntry<String, String>('URGENT', 'URGENT'),
                    MapEntry<String, String>('FINAL_NOTICE', 'FINAL_NOTICE'),
                  ],
                  onChanged: (String v) => setState(() => _level = v),
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(_error!,
                        style: const TextStyle(
                            fontSize: 11.5,
                            height: 1.4,
                            color: Color(0xFFB91C1C))),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: InkWell(
                        onTap: _loading
                            ? null
                            : () => Navigator.of(context).pop(),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border:
                                Border.all(color: HelmPalette.borderLight),
                          ),
                          child: const Text('Annuler',
                              style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF334155))),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: GradientButton(
                        label: 'Envoyer',
                        icon: Icons.send_outlined,
                        loading: _loading,
                        onPressed:
                            (_loading || _accountId.isEmpty)
                                ? null
                                : () => _send(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: text.isEmpty ? 0 : 4, top: 2),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: Color(0xFF475569),
        ),
      ),
    );
  }
}

/// Dropdown stylisé (Select web).
class _DropdownField extends StatelessWidget {
  const _DropdownField({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final String value;
  final List<MapEntry<String, String>> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _FieldLabel(label),
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: value,
              isExpanded: true,
              icon: const Icon(Icons.keyboard_arrow_down,
                  size: 18, color: Color(0xFF64748B)),
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(12),
              style: const TextStyle(
                  fontSize: 12.5, color: Color(0xFF0F172A)),
              items: items
                  .map((MapEntry<String, String> e) =>
                      DropdownMenuItem<String>(
                        value: e.value,
                        child: Text(e.key,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5)),
                      ))
                  .toList(),
              onChanged: (String? v) => onChanged(v ?? ''),
            ),
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles (parsing JSON tolérant, null-safe)
// ═══════════════════════════════════════════════════════════════════════════

class _YearOpt {
  const _YearOpt({required this.id, required this.name});

  final String id;
  final String name;

  factory _YearOpt.fromJson(Map<String, dynamic> j) => _YearOpt(
        id: _s(j['id']),
        name: _s(j['label'] ?? j['name'] ?? j['code'] ?? j['id']),
      );
}

class _Reminder {
  const _Reminder({
    required this.id,
    required this.studentAccountId,
    required this.studentName,
    required this.amountDue,
    required this.reminderLevel,
    required this.sentVia,
    required this.sentAt,
  });

  final String id;
  final String studentAccountId;
  final String studentName;
  final double amountDue;
  final String reminderLevel;
  final String sentVia;
  final String sentAt;

  factory _Reminder.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> sa = _m(j['studentAccount']);
    final Map<String, dynamic> student = _m(sa['student']);
    return _Reminder(
      id: _s(j['id']),
      studentAccountId: _s(j['studentAccountId'] ?? sa['id']),
      studentName: student.isNotEmpty
          ? '${_s(student['lastName'])} ${_s(student['firstName'])}'.trim()
          : '',
      amountDue: _d(j['amountDue']),
      reminderLevel: _s(j['reminderLevel']),
      sentVia: _s(j['sentVia']),
      sentAt: _s(j['sentAt']),
    );
  }
}

class _RecoveryAccount {
  const _RecoveryAccount({
    required this.id,
    required this.name,
    required this.balance,
  });

  final String id;
  final String name;
  final double balance;

  factory _RecoveryAccount.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> student = _m(j['student']);
    final String name = student.isNotEmpty
        ? '${_s(student['lastName'])} ${_s(student['firstName'])}'.trim()
        : _s(j['id']);
    return _RecoveryAccount(
      id: _s(j['id']),
      name: name,
      balance: _d(j['balance']),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Erreur API — extrait le message serveur
// ═══════════════════════════════════════════════════════════════════════════
class _ApiError implements Exception {
  const _ApiError(this.message);

  final String message;

  static String messageOf(Object e) {
    if (e is _ApiError) return e.message;
    if (e is DioException) {
      final dynamic data = e.response?.data;
      if (data is Map) {
        final dynamic m = data['message'];
        if (m != null && '$m'.isNotEmpty) return m.toString();
      }
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        return 'Erreur réseau — vérifiez votre connexion internet.';
      }
      return 'Erreur serveur (${e.response?.statusCode ?? 'réseau'}).';
    }
    return 'Une erreur inattendue est survenue.';
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — helpers _getRaw/_get/_clean copiés localement
// ═══════════════════════════════════════════════════════════════════════════
class _RecoveryRepo {
  _RecoveryRepo(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get _client {
    final Dio? d = _dio;
    if (d == null) throw const _ApiError('Client réseau indisponible.');
    return d;
  }

  // ── Lectures (échec silencieux) ────────────────────────────────────────

  Future<List<_Reminder>?> reminders(String academicYearId) async {
    final dynamic data = await _getRaw('/finance/recovery-reminders',
        query: <String, dynamic>{'academicYearId': academicYearId});
    if (data == null) return null;
    final List<dynamic> list =
        data is List ? data : _l(_m(data)['data']);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_Reminder.fromJson)
        .toList();
  }

  Future<List<_RecoveryAccount>?> accounts(String academicYearId) async {
    final dynamic data = await _getRaw('/finance/student-accounts',
        query: <String, dynamic>{'academicYearId': academicYearId});
    if (data == null) return null;
    final bool isArray = data is List;
    final List<dynamic> raw =
        _l(isArray ? data : _m(data)['data']);
    return raw
        .whereType<Map<String, dynamic>>()
        .map(_RecoveryAccount.fromJson)
        .toList();
  }

  Future<List<_YearOpt>> years() async {
    final dynamic data = await _getRaw('/academic-years');
    final List<dynamic> list =
        data is List ? data : _l(_m(data)['data']);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_YearOpt.fromJson)
        .where((_YearOpt y) => y.id.isNotEmpty)
        .toList();
  }

  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node =
        data['year'] is Map<String, dynamic>
            ? data['year'] as Map<String, dynamic>
            : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  Future<String?> currentYearName() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node =
        data['year'] is Map<String, dynamic>
            ? data['year'] as Map<String, dynamic>
            : data;
    final String? name = (node['label'] ?? node['name'])?.toString();
    return (name == null || name.isEmpty) ? null : name;
  }

  // ── Écritures ──────────────────────────────────────────────────────────

  /// POST /finance/recovery-reminders/manual — canal SMS (identique au web).
  Future<void> sendManualReminder({
    required String studentAccountId,
    required String level,
  }) async {
    await _send('POST', '/finance/recovery-reminders/manual',
        body: <String, dynamic>{
          'studentAccountId': studentAccountId,
          'level': level,
          'channel': 'SMS',
        });
  }

  Future<Map<String, dynamic>> runNightly() async {
    return _send('POST', '/finance/recovery-reminders/run-nightly');
  }

  // ── Bas niveau ─────────────────────────────────────────────────────────

  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res = await _client.get<dynamic>(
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

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    try {
      final Response<dynamic> res = await _client.request<dynamic>(
        path,
        data: body,
        options: Options(method: method),
      );
      final dynamic d = res.data;
      return d is Map<String, dynamic> ? d : const <String, dynamic>{};
    } on DioException catch (e) {
      throw _ApiError(_ApiError.messageOf(e));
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
