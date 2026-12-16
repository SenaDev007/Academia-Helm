import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';
import '../../../shared/widgets/official_icons.dart'; // ⭐ icône WhatsApp officielle (miroir web)

// ═══════════════════════════════════════════════════════════════════════════
// Module Finances & Économat — Onglet « Paramétrage ».
// Réplique 1:1 de `FinanceSettingsContent.tsx` (+ `PaymentConfigSection.tsx`).
//
// Endpoints NestJS (le BFF web `/api/*` est un proxy pur — mobile = direct) :
//   • GET   /finance/settings                    (chargement du formulaire)
//   • PATCH /finance/settings                    (Enregistrer)
//   • GET   /finance/settings/history            (audit des modifications)
//   • GET   /finance/settings/orion-alerts       (bandeau surveillance ORION)
//   • POST  /finance/settings/send-compta-export (test d'envoi comptable)
//   • GET   /finance/payment-config              (Paiements en ligne Fedapay)
//   • POST  /finance/payment-config              (Enregistrer la config)
// ═══════════════════════════════════════════════════════════════════════════

// API NestJS directe (le mobile n'a pas d'origine web — voir écart webhook).
const String _kApiOrigin = 'https://api.academiahelm.com';

// Tokens Tailwind exacts des cartes web.
class _Tw {
  static const Color indigo600 = Color(0xFF4F46E5);
  static const Color indigo100 = Color(0xFFE0E7FF);
  static const Color rose600 = Color(0xFFE11D48);
  static const Color rose700 = Color(0xFFBE123C);
  static const Color rose50 = Color(0xFFFFF1F2);
  static const Color rose100 = Color(0xFFFFE4E6);
  // Tokens additionnels (doc export comptable) :
  static const Color slate300 = Color(0xFFCBD5E1);
  static const Color blue700 = HelmPalette.navy700;
  static const Color rose200 = Color(0xFFFECDD3);
  static const Color amber600 = Color(0xFFD97706);
  static const Color amber700 = Color(0xFFB45309);
  static const Color amber50 = Color(0xFFFFFBEB);
  static const Color amber100 = Color(0xFFFEF3C7);
  static const Color amber200 = Color(0xFFFDE68A);
  static const Color blue600 = HelmPalette.navy600;
  static const Color blue50 = Color(0xFFEFF6FF);
  static const Color blue100 = Color(0xFFDBEAFE);
  static const Color blue200 = Color(0xFFBFDBFE);
  static const Color emerald700 = Color(0xFF047857);
  static const Color emerald600 = Color(0xFF059669);
  static const Color emerald500 = Color(0xFF10B981);
  static const Color emerald50 = Color(0xFFECFDF5);
  static const Color emerald100 = Color(0xFFD1FAE5);
  static const Color emerald200 = Color(0xFFA7F3D0);
  static const Color orange600 = Color(0xFFEA580C);
  static const Color orange100 = Color(0xFFFFEDD5);
  static const Color violet600 = Color(0xFF9333EA);
  static const Color violet700 = Color(0xFF6B21A8);
  static const Color violet50 = Color(0xFFFAF5FF);
  static const Color violet100 = Color(0xFFF3E8FF);
  static const Color violet200 = Color(0xFFE9D5FF);
  static const Color slate900 = Color(0xFF0F172A);
  static const Color slate700 = Color(0xFF334155);
  static const Color slate600 = Color(0xFF475569);
  static const Color slate500 = Color(0xFF64748B);
  static const Color slate400 = Color(0xFF94A3B8);
  static const Color slate200 = Color(0xFFE2E8F0);
  static const Color slate100 = Color(0xFFF1F5F9);
  static const Color slate50 = Color(0xFFF8FAFC);
}

/// Mois courts français (rendu `toLocaleDateString('fr-FR')` du web).
const List<String> _kMonthsFr = <String>[
  'janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin',
  'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.',
];

String _fmtDateTimeFr(String? iso) {
  final DateTime? d = iso == null ? null : DateTime.tryParse(iso);
  if (d == null) return '—';
  final String day = d.day.toString().padLeft(2, '0');
  final String hh = d.hour.toString().padLeft(2, '0');
  final String mm = d.minute.toString().padLeft(2, '0');
  return '$day ${_kMonthsFr[d.month - 1]} ${d.year}, $hh:$mm';
}

/// Config visuelle des sévérités (SEVERITY_CONFIG web).
class _SeverityCfg {
  final IconData icon;
  final Color color;
  final Color bg;
  final Color border;
  final String label;
  const _SeverityCfg(this.icon, this.color, this.bg, this.border, this.label);
}

const Map<String, _SeverityCfg> _kSeverity = <String, _SeverityCfg>{
  'CRITICAL': _SeverityCfg(
      Icons.error_outline, _Tw.rose600, _Tw.rose50, _Tw.rose200, 'Critique'),
  'WARNING': _SeverityCfg(Icons.warning_amber_rounded, _Tw.amber600, _Tw.amber50,
      _Tw.amber200, 'Avertissement'),
  'INFO': _SeverityCfg(
      Icons.info_outline, _Tw.blue600, _Tw.blue50, _Tw.blue200, 'Info'),
};

/// Config du statut ORION (STATUS_CONFIG web).
class _StatusCfg {
  final String label;
  final Color color;
  final Color bg;
  final Color border;
  final IconData icon;
  final List<Color> accent;
  const _StatusCfg(this.label, this.color, this.bg, this.border, this.icon, this.accent);
}

const _StatusCfg _kGreen = _StatusCfg(
  'Aucun changement critique récent',
  _Tw.emerald700,
  _Tw.emerald50,
  _Tw.emerald200,
  Icons.verified_user_outlined,
  <Color>[_Tw.emerald500, _Tw.emerald600],
);
const _StatusCfg _kOrange = _StatusCfg(
  'Changements modérés détectés',
  _Tw.amber700,
  _Tw.amber50,
  _Tw.amber200,
  Icons.warning_amber_rounded,
  <Color>[_Tw.amber600, _Tw.orange600],
);
const _StatusCfg _kRed = _StatusCfg(
  'Changements critiques détectés',
  _Tw.rose700,
  _Tw.rose50,
  _Tw.rose200,
  Icons.error_outline,
  <Color>[_Tw.rose600, _Tw.rose700],
);

// ═══════════════════════════════════════════════════════════════════════════
// Onglet public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceSettingsTab extends ConsumerStatefulWidget {
  const FinanceSettingsTab({super.key});

  @override
  ConsumerState<FinanceSettingsTab> createState() => _FinanceSettingsTabState();
}

class _FinanceSettingsTabState extends ConsumerState<FinanceSettingsTab> {
  final _SettingsRepository _repo = _SettingsRepository(null);

  bool _loading = true;
  String? _error;
  bool _saving = false;
  bool _sendingCompta = false;
  bool _savingPayment = false;

  // ── Formulaire (mêmes valeurs par défaut que le web) ──
  final TextEditingController _blockingThreshold = TextEditingController();
  final TextEditingController _reminderWarningDays =
      TextEditingController(text: '3');
  final TextEditingController _reminderUrgentDays =
      TextEditingController(text: '7');
  final TextEditingController _reminderFinalDays =
      TextEditingController(text: '15');
  final TextEditingController _minimumInstallmentAmount = TextEditingController();
  final TextEditingController _autoClosureTime =
      TextEditingController(text: '23:59');
  final TextEditingController _budgetAlertThreshold =
      TextEditingController(text: '85');
  final TextEditingController _expenseReceiptThreshold = TextEditingController();
  final TextEditingController _cancellationDelayHours =
      TextEditingController(text: '24');
  final TextEditingController _autoRecoveryTime =
      TextEditingController(text: '08:00');
  final TextEditingController _comptaAutoExportEmail = TextEditingController();
  final TextEditingController _fedapayPublicKey = TextEditingController();
  final TextEditingController _fedapaySecretKey = TextEditingController();
  final TextEditingController _paymentPublicKey = TextEditingController();
  final TextEditingController _paymentSecretKey = TextEditingController();

  bool _allowPartialPayment = true;
  bool _autoClosureEnabled = true;
  bool _autoRecoveryEnabled = false;
  bool _chEmail = true;
  bool _chWhatsapp = true;
  bool _chSms = false;
  String _autoRecoveryFrequency = 'DAILY';
  String _autoRecoveryMaxLevel = 'MISE_EN_DEMEURE';
  bool _comptaAutoExportEnabled = false;
  String _comptaAutoExportFormat = 'OHADA';
  int _comptaAutoExportDay = 5;
  bool _fedapayEnabled = false;

  // ── Paiement Fedapay (PaymentConfigSection) ──
  bool _paymentActive = false;
  bool _paymentLoading = true;

  // ── Données annexes ──
  List<_HistoryItem> _history = const <_HistoryItem>[];
  _OrionSettings? _orion;

  @override
  void initState() {
    super.initState();
    _repo.attach(ref.read(apiClientProvider).dio);
    _load();
  }

  @override
  void dispose() {
    _blockingThreshold.dispose();
    _reminderWarningDays.dispose();
    _reminderUrgentDays.dispose();
    _reminderFinalDays.dispose();
    _minimumInstallmentAmount.dispose();
    _autoClosureTime.dispose();
    _budgetAlertThreshold.dispose();
    _expenseReceiptThreshold.dispose();
    _cancellationDelayHours.dispose();
    _autoRecoveryTime.dispose();
    _comptaAutoExportEmail.dispose();
    _fedapayPublicKey.dispose();
    _fedapaySecretKey.dispose();
    _paymentPublicKey.dispose();
    _paymentSecretKey.dispose();
    super.dispose();
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? HelmPalette.crimson600 : HelmPalette.emeraldDeep,
    ));
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Chargement (identique au web : settings + history + orion en parallèle)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo.getSettings(),
        _repo.getSettingsHistory(),
        _repo.getSettingsOrionAlerts(),
        _repo.getPaymentConfig(),
      ]);
      if (!mounted) return;
      _applySettings(res[0] as Map<String, dynamic>?);
      setState(() {
        _history = _HistoryItem.listFrom(res[1]);
        _orion = res[2] == null
            ? null
            : _OrionSettings.fromJson(res[2] as Map<String, dynamic>);
        _loading = false;
        if (res[0] == null && res[1] == null && res[2] == null) {
          _error = 'Impossible de charger les paramètres financiers — vérifiez la connexion puis réessayez.';
        }
      });
      _applyPaymentConfig(res[3] as Map<String, dynamic>?);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _SettingsRepository.messageOf(e);
      });
    }
  }

  /// Injection du formulaire — mêmes règles (`!= null → String`) que le web.
  void _applySettings(Map<String, dynamic>? s) {
    if (s == null) return;
    _blockingThreshold.text = s['blockingThreshold'] == null
        ? ''
        : _s(s['blockingThreshold']);
    _reminderWarningDays.text =
        s['reminderWarningDays'] == null ? '3' : _s(s['reminderWarningDays']);
    _reminderUrgentDays.text =
        s['reminderUrgentDays'] == null ? '7' : _s(s['reminderUrgentDays']);
    _reminderFinalDays.text =
        s['reminderFinalDays'] == null ? '15' : _s(s['reminderFinalDays']);
    _allowPartialPayment = s['allowPartialPayment'] == null
        ? true
        : _b(s['allowPartialPayment'], def: true);
    _minimumInstallmentAmount.text = s['minimumInstallmentAmount'] == null
        ? ''
        : _s(s['minimumInstallmentAmount']);
    _autoClosureEnabled =
        s['autoClosureEnabled'] == null ? true : _b(s['autoClosureEnabled'], def: true);
    _autoClosureTime.text =
        s['autoClosureTime'] == null ? '23:59' : _s(s['autoClosureTime']);
    _budgetAlertThreshold.text =
        s['budgetAlertThreshold'] == null ? '85' : _s(s['budgetAlertThreshold']);
    _expenseReceiptThreshold.text = s['expenseReceiptThreshold'] == null
        ? ''
        : _s(s['expenseReceiptThreshold']);
    _cancellationDelayHours.text = s['cancellationDelayHours'] == null
        ? '24'
        : _s(s['cancellationDelayHours']);
    _autoRecoveryEnabled =
        s['autoRecoveryEnabled'] == null ? false : _b(s['autoRecoveryEnabled']);
    final dynamic rawChannels = s['autoRecoveryChannels'];
    Map<String, dynamic> channels = const <String, dynamic>{
      'email': true,
      'whatsapp': true,
      'sms': false,
    };
    if (rawChannels is Map<String, dynamic>) {
      channels = <String, dynamic>{
        'email': true,
        'whatsapp': true,
        'sms': false,
        ...rawChannels,
      };
    } else if (rawChannels is String && rawChannels.isNotEmpty) {
      try {
        final dynamic parsed = jsonDecode(rawChannels);
        if (parsed is Map<String, dynamic>) {
          channels = <String, dynamic>{
            'email': true,
            'whatsapp': true,
            'sms': false,
            ...parsed,
          };
        }
      } catch (_) {
        // JSON invalide → valeurs par défaut
      }
    }
    _chEmail = _b(channels['email'], def: true);
    _chWhatsapp = _b(channels['whatsapp'], def: true);
    _chSms = _b(channels['sms']);
    _autoRecoveryFrequency = s['autoRecoveryFrequency'] == null
        ? 'DAILY'
        : _s(s['autoRecoveryFrequency']);
    _autoRecoveryTime.text =
        s['autoRecoveryTime'] == null ? '08:00' : _s(s['autoRecoveryTime']);
    _autoRecoveryMaxLevel = s['autoRecoveryMaxLevel'] == null
        ? 'MISE_EN_DEMEURE'
        : _s(s['autoRecoveryMaxLevel']);
    _comptaAutoExportEnabled = s['comptaAutoExportEnabled'] == null
        ? false
        : _b(s['comptaAutoExportEnabled']);
    _comptaAutoExportEmail.text = s['comptaAutoExportEmail'] == null
        ? ''
        : _s(s['comptaAutoExportEmail']);
    _comptaAutoExportFormat = s['comptaAutoExportFormat'] == null
        ? 'OHADA'
        : _s(s['comptaAutoExportFormat']);
    _comptaAutoExportDay =
        s['comptaAutoExportDay'] == null ? 5 : (_i(s['comptaAutoExportDay']) ?? 5);
    _fedapayEnabled =
        s['fedapayEnabled'] == null ? false : _b(s['fedapayEnabled']);
    _fedapayPublicKey.text =
        s['fedapayPublicKey'] == null ? '' : _s(s['fedapayPublicKey']);
    _fedapaySecretKey.clear(); // le secret masqué n'est jamais ré-affiché (web)
  }

  void _applyPaymentConfig(Map<String, dynamic>? data) {
    if (!mounted) return;
    setState(() {
      if (data != null && data['message'] == null) {
        _paymentActive = _b(data['isActive']);
        _paymentPublicKey.text = _s(data['fedapayPublicKey']);
        _paymentSecretKey.text = _s(data['fedapaySecretKey']);
      }
      _paymentLoading = false;
    });
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Actions
  // ─────────────────────────────────────────────────────────────────────────
  String? _numOrNull(TextEditingController c) =>
      c.text.trim().isEmpty ? null : _s(c.text.trim());

  /// `numOrUndef` web : vide → champ omis ; « 0 » doit rester envoyé.
  Map<String, dynamic> _buildPayload() {
    final Map<String, dynamic> payload = <String, dynamic>{
      if (_numOrNull(_blockingThreshold) != null)
        'blockingThreshold': num.tryParse(_blockingThreshold.text.trim()),
      if (_numOrNull(_reminderWarningDays) != null)
        'reminderWarningDays': num.tryParse(_reminderWarningDays.text.trim()),
      if (_numOrNull(_reminderUrgentDays) != null)
        'reminderUrgentDays': num.tryParse(_reminderUrgentDays.text.trim()),
      if (_numOrNull(_reminderFinalDays) != null)
        'reminderFinalDays': num.tryParse(_reminderFinalDays.text.trim()),
      'allowPartialPayment': _allowPartialPayment,
      'minimumInstallmentAmount': _minimumInstallmentAmount.text.trim().isEmpty
          ? null
          : num.tryParse(_minimumInstallmentAmount.text.trim()),
      'autoClosureEnabled': _autoClosureEnabled,
      'autoClosureTime': _autoClosureTime.text.trim(),
      if (_numOrNull(_budgetAlertThreshold) != null)
        'budgetAlertThreshold': num.tryParse(_budgetAlertThreshold.text.trim()),
      'expenseReceiptThreshold': _expenseReceiptThreshold.text.trim().isEmpty
          ? null
          : num.tryParse(_expenseReceiptThreshold.text.trim()),
      if (_numOrNull(_cancellationDelayHours) != null)
        'cancellationDelayHours': num.tryParse(_cancellationDelayHours.text.trim()),
      'autoRecoveryEnabled': _autoRecoveryEnabled,
      'autoRecoveryChannels': jsonEncode(<String, bool>{
        'email': _chEmail,
        'whatsapp': _chWhatsapp,
        'sms': _chSms,
      }),
      'autoRecoveryFrequency': _autoRecoveryFrequency,
      'autoRecoveryTime': _autoRecoveryTime.text.trim(),
      'autoRecoveryMaxLevel': _autoRecoveryMaxLevel,
      'comptaAutoExportEnabled': _comptaAutoExportEnabled,
      'comptaAutoExportEmail':
          _comptaAutoExportEmail.text.trim().isEmpty ? null : _comptaAutoExportEmail.text.trim(),
      'comptaAutoExportFormat': _comptaAutoExportFormat,
      'comptaAutoExportDay': _comptaAutoExportDay,
      'fedapayEnabled': _fedapayEnabled,
    };
    // Clés Fedapay legacy : n'envoyer que si saisies (web identique).
    if (_fedapayPublicKey.text.trim().isNotEmpty) {
      payload['fedapayPublicKey'] = _fedapayPublicKey.text.trim();
    }
    final String secret = _fedapaySecretKey.text.trim();
    if (secret.isNotEmpty && !secret.contains('****')) {
      payload['fedapaySecretKey'] = secret;
    }
    return payload;
  }

  Future<void> _save() async {
    if (_saving || _loading) return;
    setState(() => _saving = true);
    final ({bool ok, String error}) r =
        await _repo.updateSettings(_buildPayload());
    if (!mounted) return;
    if (r.ok) {
      _snack('✅ Paramètres enregistrés — la configuration a bien été persistée.');
      // Re-chargement complet pour confirmer la persistance (comportement web).
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo.getSettings(),
        _repo.getSettingsHistory(),
        _repo.getSettingsOrionAlerts(),
      ]);
      if (!mounted) return;
      _applySettings(res[0] as Map<String, dynamic>?);
      setState(() {
        _history = _HistoryItem.listFrom(res[1]);
        _orion = res[2] == null
            ? null
            : _OrionSettings.fromJson(res[2] as Map<String, dynamic>);
      });
    } else {
      _snack('❌ Erreur d\u2019enregistrement : ${r.error}', error: true);
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _sendTestCompta() async {
    if (_comptaAutoExportEmail.text.trim().isEmpty) {
      _snack('❌ Email manquant — saisissez d\u2019abord l\u2019email du comptable.',
          error: true);
      return;
    }
    setState(() => _sendingCompta = true);
    // 1. Sauvegarde de la config export (web identique).
    await _repo.updateSettings(<String, dynamic>{
      'comptaAutoExportEnabled': _comptaAutoExportEnabled,
      'comptaAutoExportEmail': _comptaAutoExportEmail.text.trim().isEmpty
          ? null
          : _comptaAutoExportEmail.text.trim(),
      'comptaAutoExportFormat': _comptaAutoExportFormat,
      'comptaAutoExportDay': _comptaAutoExportDay,
    });
    // 2. Déclenchement manuel de l'envoi.
    final ({bool ok, String message}) r = await _repo.sendComptaExportTest();
    if (!mounted) return;
    setState(() => _sendingCompta = false);
    if (r.ok) {
      _snack('✅ Export envoyé — ${r.message.isNotEmpty ? r.message : 'email envoyé '
          'à ${_comptaAutoExportEmail.text.trim()}'}');
    } else {
      _snack('❌ Envoi impossible — ${r.message}', error: true);
    }
  }

  Future<void> _savePaymentConfig() async {
    if (_savingPayment) return;
    setState(() => _savingPayment = true);
    final ({bool ok, String error}) r = await _repo.savePaymentConfig(
      <String, dynamic>{
        'provider': 'fedapay',
        'isActive': _paymentActive,
        'fedapayPublicKey': _paymentPublicKey.text.trim(),
        'fedapaySecretKey': _paymentSecretKey.text.trim(),
        'webhookSecret': '',
      },
    );
    if (!mounted) return;
    setState(() => _savingPayment = false);
    if (r.ok) {
      _snack('✅ Configuration enregistrée — les paiements en ligne utilisent '
          'votre propre compte Fedapay.');
    } else {
      _snack('❌ Erreur : ${r.error}', error: true);
    }
  }

  Future<void> _copyWebhookUrl(String tenantId) async {
    final String url =
        '$_kApiOrigin/api/finance/payments/fedapay/webhook?tenantId=$tenantId';
    await Clipboard.setData(ClipboardData(text: url));
    _snack('✅ URL copiée — collez-la dans votre dashboard Fedapay.');
  }

  /// Documentation de l'export comptable (DocComptabiliteModal web) —
  /// contenu informatif statique, aucun appel API.
  void _openDocCompta() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => const _DocComptaSheet(),
    );
  }

  Future<void> _pickTime(TextEditingController ctrl) async {
    final List<String> parts = ctrl.text.split(':');
    final int hour = int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? 0;
    final int minute =
        parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: hour.clamp(0, 23), minute: minute.clamp(0, 59)),
      builder: (BuildContext c, Widget? child) => Theme(
        data: Theme.of(c)
            .copyWith(colorScheme: Theme.of(c).colorScheme.copyWith(primary: HelmPalette.navySite)),
        child: child!,
      ),
    );
    if (picked != null) {
      ctrl.text =
          '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // UI
  // ─────────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final _StatusCfg orionStatus = _orion == null
        ? _kGreen
        : (_orion!.status == 'RED'
            ? _kRed
            : (_orion!.status == 'ORANGE' ? _kOrange : _kGreen));
    final String tenantId =
        ref.read(authControllerProvider).tenant?.id ?? '';

    if (_error != null && !_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          ErrorPanel(message: _error!, onRetry: _load),
        ],
      );
    }

    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── En-tête + sauvegarde (barre sticky web → bouton d'en-tête mobile) ──
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const <Widget>[
                    Text(
                      'Paramètres financiers',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Blocage, relances, clôture, budget, paiements en ligne',
                      style: TextStyle(
                          fontSize: 11, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              GradientButton(
                label: _saving ? 'Enregistrement…' : 'Enregistrer',
                icon: Icons.save_outlined,
                loading: _saving,
                onPressed: _save,
                height: 42,
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (_loading) ...<Widget>[
            for (int i = 0; i < 6; i++)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: ShimmerBox(width: double.infinity, height: 120, radius: 14),
              ),
          ] else ...<Widget>[
            // ── 1. Bandeau ORION — Surveillance Paramétrage ──
            if (_orion != null)
              FadeSlideIn(
                delay: const Duration(milliseconds: 60),
                child: _orionBanner(orionStatus),
              ),
            if (_orion != null) const SizedBox(height: 14),

            // ── 2. Grille de cartes de configuration ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 120),
              child: _cardBlocage(),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              delay: const Duration(milliseconds: 180),
              child: _cardPaiement(),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              delay: const Duration(milliseconds: 240),
              child: _cardCloture(),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              delay: const Duration(milliseconds: 300),
              child: _cardBudget(),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              delay: const Duration(milliseconds: 360),
              child: _cardAnnulation(),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              delay: const Duration(milliseconds: 420),
              child: _cardRelanceAuto(),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              delay: const Duration(milliseconds: 480),
              child: _cardCompta(),
            ),
            const SizedBox(height: 14),

            // ── 3. Paiements en ligne — Fedapay ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 540),
              child: _cardFedapay(tenantId),
            ),
            const SizedBox(height: 14),

            // ── 4. Historique des modifications ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 600),
              child: _historyCard(),
            ),
          ],
        ],
      ),
    );
  }

  // ── Bandeau ORION ──
  Widget _orionBanner(_StatusCfg cfg) {
    final _OrionSettings o = _orion!;
    final bool hasStats = o.total > 0;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cfg.bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cfg.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: cfg.accent,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(cfg.icon, size: 21, color: Colors.white),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'ORION — Surveillance Paramétrage',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: cfg.color,
                      ),
                    ),
                    Text(
                      cfg.label,
                      style: const TextStyle(
                          fontSize: 11.5, color: _Tw.slate700),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (hasStats) ...<Widget>[
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(child: _statBox('${o.critical}', 'Critiques', _Tw.rose600, _Tw.rose200)),
                const SizedBox(width: 8),
                Expanded(child: _statBox('${o.warning}', 'Avertissements', _Tw.amber600, _Tw.amber200)),
                const SizedBox(width: 8),
                Expanded(child: _statBox('${o.info}', 'Infos', _Tw.blue600, _Tw.blue200)),
                const SizedBox(width: 8),
                Expanded(child: _statBox('${o.total}', 'Total', _Tw.slate700, _Tw.slate200)),
              ],
            ),
            const SizedBox(height: 12),
            for (int i = 0; i < o.alerts.length && i < 5; i++)
              _orionAlertRow(o.alerts[i]),
          ] else ...<Widget>[
            const SizedBox(height: 8),
            Text(
              '🟢 Aucun changement critique récent. Les paramètres financiers sont stables.',
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: Colors.grey.shade700,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _statBox(String value, String label, Color fg, Color border) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Column(
        children: <Widget>[
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
          Text(
            label.toUpperCase(),
            style: TextStyle(
              fontSize: 8.5,
              letterSpacing: 0.3,
              fontWeight: FontWeight.w600,
              color: Colors.grey.shade500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _orionAlertRow(_OrionItem a) {
    final _SeverityCfg cfg = _kSeverity[a.severity] ?? _kSeverity['INFO']!;
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cfg.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(cfg.icon, size: 15, color: cfg.color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  a.message,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: cfg.color,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${_fmtDateTimeFr(a.date)}${a.performedBy.isNotEmpty ? ' · par ${a.performedBy}' : ''}',
                  style: const TextStyle(
                      fontSize: 10, color: _Tw.slate500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Carte « Blocage & Recouvrement » ──
  Widget _cardBlocage() {
    return _SettingsCard(
      icon: Icons.lock_outline,
      iconColor: _Tw.rose600,
      iconBg: _Tw.rose100,
      title: 'Blocage & Recouvrement',
      description: 'Seuil de blocage automatique et cycles de relance',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _numField(
            label: 'Seuil de blocage (XOF)',
            hint: '0',
            ctrl: _blockingThreshold,
            fieldHint: 'Solde à partir duquel l\u2019élève est automatiquement bloqué. Laisser vide pour désactiver.',
          ),
          const SizedBox(height: 12),
          const Text(
            'JOURS DE RELANCE',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: _Tw.slate600,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Warning',
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: _Tw.amber600)),
                    const SizedBox(height: 4),
                    _smallNumField(_reminderWarningDays),
                    const SizedBox(height: 2),
                    Text('J+3',
                        style: TextStyle(
                            fontSize: 9.5, color: Colors.grey.shade400)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Urgent',
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: _Tw.orange600)),
                    const SizedBox(height: 4),
                    _smallNumField(_reminderUrgentDays),
                    const SizedBox(height: 2),
                    Text('J+7',
                        style: TextStyle(
                            fontSize: 9.5, color: Colors.grey.shade400)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Final',
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: _Tw.rose600)),
                    const SizedBox(height: 4),
                    _smallNumField(_reminderFinalDays),
                    const SizedBox(height: 2),
                    Text('J+15',
                        style: TextStyle(
                            fontSize: 9.5, color: Colors.grey.shade400)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Carte « Paiement » ──
  Widget _cardPaiement() {
    return _SettingsCard(
      icon: Icons.credit_card,
      iconColor: _Tw.indigo600,
      iconBg: _Tw.indigo100,
      title: 'Paiement',
      description: 'Paiements partiels et montant minimum',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _ToggleSwitch(
            checked: _allowPartialPayment,
            onChanged: (bool v) => setState(() => _allowPartialPayment = v),
            label: 'Paiement partiel autorisé',
            description:
                'Autorise les parents à payer en plusieurs fois, sans respecter l\u2019ordre des tranches.',
          ),
          const SizedBox(height: 12),
          _numField(
            label: 'Montant minimum par paiement (XOF)',
            hint: 'Optionnel',
            ctrl: _minimumInstallmentAmount,
            fieldHint:
                'Laisser vide pour aucun minimum. S\u2019applique à chaque transaction.',
          ),
        ],
      ),
    );
  }

  // ── Carte « Clôture journalière » ──
  Widget _cardCloture() {
    return _SettingsCard(
      icon: Icons.schedule,
      iconColor: _Tw.amber600,
      iconBg: _Tw.amber100,
      title: 'Clôture journalière',
      description: 'Clôture automatique des caisses à heure fixe',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _ToggleSwitch(
            checked: _autoClosureEnabled,
            onChanged: (bool v) => setState(() => _autoClosureEnabled = v),
            label: 'Clôture automatique activée',
            description:
                'Le cron ferme chaque soir les caisses ouvertes à l\u2019heure configurée.',
          ),
          const SizedBox(height: 12),
          _timeField(
            label: 'Heure de clôture auto',
            ctrl: _autoClosureTime,
            fieldHint: 'Format 24h — ex : 23:59',
          ),
        ],
      ),
    );
  }

  // ── Carte « Budget & Alertes » ──
  Widget _cardBudget() {
    final double pct =
        (double.tryParse(_budgetAlertThreshold.text) ?? 0).clamp(0.0, 100.0);
    return _SettingsCard(
      icon: Icons.trending_up,
      iconColor: _Tw.blue600,
      iconBg: _Tw.blue100,
      title: 'Budget & Alertes',
      description: 'Seuil de déclenchement des alertes ORION',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _numField(
            label: 'Seuil d\u2019alerte budget (%)',
            hint: '85',
            ctrl: _budgetAlertThreshold,
            fieldHint:
                'ORION déclenche une alerte quand une catégorie de dépense atteint ce pourcentage du budget alloué.',
            suffix: '%',
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Container(
            height: 8,
            decoration: BoxDecoration(
              color: _Tw.slate100,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: pct / 100,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: <Color>[_Tw.blue600, _Tw.indigo600],
                    ),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'Alerte à ${_budgetAlertThreshold.text.isEmpty ? 0 : _budgetAlertThreshold.text}% du budget',
            textAlign: TextAlign.right,
            style: TextStyle(
                fontSize: 10.5, color: Colors.grey.shade500),
          ),
          const Divider(height: 22, color: _Tw.slate100),
          _numField(
            label: 'Seuil justificatif dépense (XOF)',
            hint: 'ex: 50000',
            ctrl: _expenseReceiptThreshold,
            fieldHint:
                'Montant au-dessus duquel un justificatif (reçu/facture) est obligatoire. Laisser vide pour désactiver.',
          ),
        ],
      ),
    );
  }

  // ── Carte « Annulation des transactions » ──
  Widget _cardAnnulation() {
    return _SettingsCard(
      icon: Icons.error_outline,
      iconColor: _Tw.orange600,
      iconBg: _Tw.orange100,
      title: 'Annulation des transactions',
      description: 'Délai avant escalation des droits d\u2019annulation',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _numField(
            label: 'Délai d\u2019annulation (heures)',
            hint: '24',
            ctrl: _cancellationDelayHours,
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _Tw.slate50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _Tw.slate200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'ÉCHELLE DES DROITS D\u2019ANNULATION',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: _Tw.slate700,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _rightDot(
                        'Comptable', 'Avant le délai', _Tw.emerald500, _Tw.emerald200, _Tw.emerald700),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: _rightDot(
                        'Directeur', 'Après le délai', _Tw.amber600, _Tw.amber200, _Tw.amber700),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: _rightDot(
                        'Promoteur', 'Après clôture', _Tw.rose600, _Tw.rose200, _Tw.rose700),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _rightDot(String title, String subtitle, Color dot, Color border, Color fg) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(height: 5),
          Text(
            title,
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: fg),
          ),
          Text(
            subtitle,
            style: TextStyle(fontSize: 9.5, color: Colors.grey.shade600),
          ),
        ],
      ),
    );
  }

  // ── Carte « Relance automatique » ──
  Widget _cardRelanceAuto() {
    return _SettingsCard(
      icon: Icons.notifications_active_outlined,
      iconColor: _Tw.violet600,
      iconBg: _Tw.violet100,
      title: 'Relance automatique',
      description:
          'Envoi automatique de relances multi-canal (email + WhatsApp + SMS) selon l\u2019ancienneté des arriérés',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _ToggleSwitch(
            checked: _autoRecoveryEnabled,
            onChanged: (bool v) => setState(() => _autoRecoveryEnabled = v),
            label: 'Activer la relance automatique',
            description:
                'Le cron vérifie toutes les heures les arriérés éligibles et envoie les relances selon l\u2019ancienneté.',
          ),
          if (_autoRecoveryEnabled) ...<Widget>[
            const SizedBox(height: 14),
            const Text(
              'CANAUX DE RELANCE',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: _Tw.slate600,
              ),
            ),
            const SizedBox(height: 6),
            _channelBox(
              icon: Icons.mail_outline,
              title: 'Email',
              subtitle: 'Relance par email au parent',
              value: _chEmail,
              onChanged: (bool v) => setState(() => _chEmail = v),
            ),
            const SizedBox(height: 7),
            // ⭐ 2026-12-12 — VRAIE icône WhatsApp officielle (miroir web
            // OfficialIcons.tsx) au lieu du Material générique.
            _channelBox(
              icon: Icons.chat_bubble_outline,
              customIcon: OfficialIcons.whatsapp(size: 18),
              title: 'WhatsApp',
              subtitle: 'Message WhatsApp au parent',
              value: _chWhatsapp,
              onChanged: (bool v) => setState(() => _chWhatsapp = v),
            ),
            const SizedBox(height: 7),
            _channelBox(
              icon: Icons.sms_outlined,
              title: 'SMS',
              subtitle: 'SMS court au parent',
              value: _chSms,
              onChanged: (bool v) => setState(() => _chSms = v),
            ),
            const SizedBox(height: 14),
            _dropdownField(
              label: 'Fréquence',
              hint: 'Quotidienne ou hebdomadaire',
              value: _autoRecoveryFrequency,
              items: const <MapEntry<String, String>>[
                MapEntry<String, String>('DAILY', 'Quotidienne'),
                MapEntry<String, String>('WEEKLY', 'Hebdomadaire (lundi)'),
              ],
              onChanged: (String v) => setState(() => _autoRecoveryFrequency = v),
            ),
            const SizedBox(height: 12),
            _timeField(
              label: 'Heure d\u2019exécution',
              ctrl: _autoRecoveryTime,
              fieldHint: 'Format 24h — ex : 08:00',
            ),
            const SizedBox(height: 12),
            _dropdownField(
              label: 'Niveau maximum',
              hint: 'Niveau de relance le plus élevé à envoyer automatiquement',
              value: _autoRecoveryMaxLevel,
              items: const <MapEntry<String, String>>[
                MapEntry<String, String>('PREMIERE_RELANCE', 'Première relance (J+3)'),
                MapEntry<String, String>('DEUXIEME_RELANCE', 'Deuxième relance (J+7)'),
                MapEntry<String, String>('MISE_EN_DEMEURE', 'Mise en demeure (J+15)'),
              ],
              onChanged: (String v) => setState(() => _autoRecoveryMaxLevel = v),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _Tw.violet50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _Tw.violet200),
              ),
              child: const Text(
                'Rappel : les jours de relance (J+3, J+7, J+15) sont configurés dans '
                'la carte « Blocage & Recouvrement » ci-dessus. Le système utilise '
                'ces valeurs pour déterminer automatiquement le niveau de chaque '
                'relance envoyée.',
                style: TextStyle(
                  fontSize: 10.8,
                  height: 1.4,
                  color: _Tw.violet700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Carte « Export comptable automatique » ──
  Widget _cardCompta() {
    return _SettingsCard(
      icon: Icons.mail_outline,
      iconColor: _Tw.emerald600,
      iconBg: _Tw.emerald100,
      title: 'Export comptable automatique',
      description:
          'Envoi automatique mensuel du fichier comptable (FEC / OHADA / CSV) au comptable de l\u2019établissement',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _ToggleSwitch(
            checked: _comptaAutoExportEnabled,
            onChanged: (bool v) => setState(() => _comptaAutoExportEnabled = v),
            label: 'Activer l\u2019export comptable automatique mensuel',
            description:
                'Le cron envoie automatiquement le fichier comptable du mois précédent au comptable configuré, le jour du mois choisi.',
          ),
          if (_comptaAutoExportEnabled) ...<Widget>[
            const SizedBox(height: 14),
            _textFormField(
              label: 'Email du comptable',
              hint: 'comptable@ecole.bj',
              ctrl: _comptaAutoExportEmail,
              fieldHint: 'Adresse email destinataire du fichier comptable',
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 12),
            _dropdownField(
              label: 'Format d\u2019export',
              hint: 'FEC (France), OHADA (Bénin) ou CSV universel',
              value: _comptaAutoExportFormat,
              items: const <MapEntry<String, String>>[
                MapEntry<String, String>('OHADA', 'OHADA — CSV SYSCOHADA (Bénin)'),
                MapEntry<String, String>(
                    'FEC', 'FEC — Fichier d\u2019Écritures Comptables (France)'),
                MapEntry<String, String>('CSV', 'CSV universel — mappable librement'),
              ],
              onChanged: (String v) => setState(() => _comptaAutoExportFormat = v),
            ),
            const SizedBox(height: 12),
            _dropdownField(
              label: 'Jour d\u2019envoi',
              hint: 'Jour du mois (1-28) où le fichier est envoyé',
              value: '$_comptaAutoExportDay',
              items: List<MapEntry<String, String>>.generate(
                28,
                (int i) => MapEntry<String, String>(
                    '${i + 1}', '${i + 1} du mois'),
              ),
              onChanged: (String v) =>
                  setState(() => _comptaAutoExportDay = int.tryParse(v) ?? 5),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _Tw.emerald50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _Tw.emerald200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  RichText(
                    text: const TextSpan(
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.45,
                        color: _Tw.emerald700,
                      ),
                      children: <InlineSpan>[
                        TextSpan(
                          text: '📅 Période exportée : ',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        TextSpan(
                          text:
                              'le jour du mois choisi, le système envoie le fichier comptable du mois précédent complet (du 1er au dernier jour).',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Exemple : avec jour = 5, le 5 février, le fichier de janvier est envoyé.',
                    style: TextStyle(
                      fontSize: 10,
                      color: _Tw.emerald700.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _Tw.slate50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _Tw.slate200),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Tester l\u2019envoi maintenant',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: _Tw.slate700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Déclenche immédiatement l\u2019envoi du fichier du mois précédent.',
                          style: TextStyle(
                              fontSize: 10, color: Colors.grey.shade500),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  GradientButton(
                    label: _sendingCompta ? 'Envoi…' : 'Tester l\u2019envoi',
                    icon: Icons.send_outlined,
                    loading: _sendingCompta,
                    onPressed:
                        (_sendingCompta || _comptaAutoExportEmail.text.trim().isEmpty)
                            ? null
                            : _sendTestCompta,
                    height: 38,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _Tw.violet50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _Tw.violet100),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    '💡 Logiciels compatibles : Sage (100, OHADA, Bénin), Ciel, '
                    'EBP, QuickBooks, Pennylane, Yooz, Odoo, Dex, Compta Bénin, '
                    'Xero, Free Acomba.',
                    style: TextStyle(
                      fontSize: 10.8,
                      height: 1.45,
                      color: _Tw.violet700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  InkWell(
                    onTap: _openDocCompta,
                    borderRadius: BorderRadius.circular(6),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(Icons.menu_book_outlined,
                              size: 12, color: _Tw.violet700),
                          SizedBox(width: 4),
                          Text(
                            'Voir la documentation complète',
                            style: TextStyle(
                              fontSize: 10.8,
                              fontWeight: FontWeight.w800,
                              color: _Tw.violet700,
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'pour la procédure d\u2019import dans chaque logiciel.',
                    style: TextStyle(
                      fontSize: 10.2,
                      height: 1.4,
                      color: _Tw.violet700,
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

  // ── Carte « Paiements en ligne — Fedapay » (PaymentConfigSection) ──
  Widget _cardFedapay(String tenantId) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _Tw.slate200),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[_Tw.violet50, Colors.white],
              ),
              border: Border(bottom: BorderSide(color: _Tw.slate100)),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _Tw.violet100,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.credit_card,
                      size: 20, color: _Tw.violet600),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Paiements en ligne — Configuration par établissement',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _Tw.slate900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Chaque école configure son propre compte Fedapay. Les fonds sont versés directement sur le compte de l\u2019établissement.',
                        style: TextStyle(
                            fontSize: 10.5, color: Colors.grey.shade500),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: _paymentLoading
                ? const ShimmerBox(width: double.infinity, height: 180, radius: 12)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Text(
                                  'Paiements en ligne',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: _Tw.slate700,
                                  ),
                                ),
                                Text(
                                  'Configurez Fedapay pour accepter les paiements Mobile Money des parents',
                                  style: TextStyle(
                                      fontSize: 10.5,
                                      color: Colors.grey.shade500),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: _paymentActive
                                  ? _Tw.emerald100
                                  : _Tw.slate100,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              _paymentActive ? '✅ Activé' : 'Désactivé',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: _paymentActive
                                    ? _Tw.emerald700
                                    : _Tw.slate600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _Tw.blue50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _Tw.blue200),
                        ),
                        child: const Text(
                          'Comment ça marche ? Chaque école configure son PROPRE '
                          'compte Fedapay. L\u2019argent des paiements va directement '
                          'sur le compte de l\u2019école, jamais sur le nôtre. Academia '
                          'Helm est l\u2019orchestrateur (SaaS), pas l\u2019intermédiaire financier.',
                          style: TextStyle(
                            fontSize: 10.8,
                            height: 1.4,
                            color: HelmPalette.navy800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      // Fournisseur — Fedapay uniquement (web identique)
                      Text('FOURNISSEUR DE PAIEMENT', style: _kSectionLabel),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _Tw.violet50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _Tw.violet200),
                        ),
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: _Tw.violet200),
                              ),
                              child: const Icon(Icons.account_balance_wallet_outlined,
                                  size: 18, color: _Tw.violet600),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  const Text(
                                    'Fedapay',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF4C1D95),
                                    ),
                                  ),
                                  Text(
                                    'MTN, Moov, Celtiis — recommandé pour le Bénin',
                                    style: TextStyle(
                                        fontSize: 10.5, color: Colors.grey.shade600),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _ToggleSwitch(
                        checked: _paymentActive,
                        onChanged: (bool v) => setState(() => _paymentActive = v),
                        label: 'Activer les paiements en ligne',
                        description:
                            'Permet aux parents de payer la scolarité depuis leur espace',
                      ),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _Tw.violet50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _Tw.violet200),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              '🔑 Clés API Fedapay',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF4C1D95),
                              ),
                            ),
                            const SizedBox(height: 10),
                            _textFormField(
                              label: 'Public Key',
                              hint: 'pk_live_xxxxxxxx',
                              ctrl: _paymentPublicKey,
                              fieldHint:
                                  'Utilisée côté client pour le checkout widget. Masquée pour des raisons de sécurité.',
                              obscure: true,
                            ),
                            const SizedBox(height: 10),
                            _textFormField(
                              label: 'Secret Key',
                              hint: 'sk_live_xxxxxxxx',
                              ctrl: _paymentSecretKey,
                              fieldHint:
                                  'Utilisée côté serveur pour vérifier les transactions. Ne jamais exposer côté client.',
                              obscure: true,
                            ),
                            const SizedBox(height: 12),
                            // URL Webhook (web : window.location.origin — mobile : API directe)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: _Tw.violet100.withValues(alpha: 0.5),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: _Tw.violet200),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  const Text(
                                    '🔗 URL Webhook à configurer chez Fedapay',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF4C1D95),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Copiez cette URL dans votre dashboard Fedapay → Settings → Webhooks. Elle contient '
                                    'l\u2019identifiant de votre école (tenantId) pour que le système puisse identifier vos paiements.',
                                    style: TextStyle(
                                        fontSize: 10,
                                        height: 1.35,
                                        color: Colors.grey.shade600),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 9),
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius: BorderRadius.circular(9),
                                            border:
                                                Border.all(color: _Tw.violet200),
                                          ),
                                          child: Text(
                                            tenantId.isEmpty
                                                ? '/api/finance/payments/fedapay/webhook?tenantId=…'
                                                : '$_kApiOrigin/api/finance/payments/fedapay/webhook?tenantId=$tenantId',
                                            style: const TextStyle(
                                              fontSize: 9.5,
                                              fontFamily: 'monospace',
                                              color: Color(0xFF4C1D95),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      _OutlineSmallButton(
                                        label: 'Copier',
                                        onPressed: tenantId.isEmpty
                                            ? null
                                            : () => _copyWebhookUrl(tenantId),
                                      ),
                                    ],
                                  ),
                                  if (tenantId.isEmpty) ...<Widget>[
                                    const SizedBox(height: 6),
                                    const Text(
                                      '⚠️ Identifiant d\u2019école non disponible — rechargez la page.',
                                      style: TextStyle(
                                          fontSize: 9.5, color: _Tw.violet700),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Récupérez vos clés sur fedapay.com → Dashboard → Settings → API Keys.',
                              style: TextStyle(
                                  fontSize: 10.5, color: Colors.grey.shade600),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      GradientButton(
                        label: _savingPayment
                            ? 'Enregistrement…'
                            : 'Enregistrer la configuration',
                        icon: Icons.save_outlined,
                        loading: _savingPayment,
                        onPressed: _savePaymentConfig,
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  // ── Carte « Historique des modifications » ──
  Widget _historyCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _Tw.slate200),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[_Tw.slate50, Colors.white],
              ),
              border: Border(bottom: BorderSide(color: _Tw.slate100)),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _Tw.slate200,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.history, size: 20, color: _Tw.slate700),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Historique des modifications',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _Tw.slate900,
                        ),
                      ),
                      Text(
                        'Audit complet des changements appliqués aux paramètres financiers.',
                        style: TextStyle(
                            fontSize: 10.5, color: Colors.grey.shade500),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: _Tw.slate200),
                  ),
                  child: Text(
                    '${_history.length} entrée${_history.length > 1 ? 's' : ''}',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: _Tw.slate600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: _history.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Column(
                      children: <Widget>[
                        Icon(Icons.history, size: 34, color: Colors.grey.shade300),
                        const SizedBox(height: 8),
                        Text(
                          'Aucune modification enregistrée pour le moment.',
                          style: TextStyle(
                              fontSize: 12,
                              fontStyle: FontStyle.italic,
                              color: Colors.grey.shade500),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: <Widget>[
                      for (int i = 0; i < _history.length && i < 15; i++)
                        _historyRow(_history[i]),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _historyRow(_HistoryItem h) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.only(left: 12),
      decoration: const BoxDecoration(
        border: Border(left: BorderSide(color: _Tw.slate200, width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: _Tw.slate200),
                ),
                child: Text(
                  h.action.isEmpty ? 'UPDATE' : h.action,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    fontFamily: 'monospace',
                    color: _Tw.slate700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  h.performedByName.isNotEmpty
                      ? 'par ${h.performedByName}${h.performedByRole.isNotEmpty ? ' (${h.performedByRole})' : ''}'
                      : '',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 10.5, color: Colors.grey.shade600),
                ),
              ),
              Text(
                _fmtDateTimeFr(h.performedAt),
                style: TextStyle(
                    fontSize: 9.5, fontFamily: 'monospace', color: _Tw.slate400),
              ),
            ],
          ),
          if (h.criticalChanges.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            for (final _OrionItem c in h.criticalChanges)
              Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: (_kSeverity[c.severity] ?? _kSeverity['INFO']!).bg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      (_kSeverity[c.severity] ?? _kSeverity['INFO']!).icon,
                      size: 12,
                      color: (_kSeverity[c.severity] ?? _kSeverity['INFO']!).color,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        c.message,
                        style: TextStyle(
                          fontSize: 10,
                          color: (_kSeverity[c.severity] ?? _kSeverity['INFO']!).color,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (h.changedKeys.isNotEmpty) ...<Widget>[
            const SizedBox(height: 5),
            Wrap(
              spacing: 5,
              runSpacing: 4,
              children: <Widget>[
                Text(
                  'Champs modifiés :',
                  style: TextStyle(
                      fontSize: 10, color: Colors.grey.shade600),
                ),
                for (final String k in h.changedKeys)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: _Tw.slate100,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: _Tw.slate200),
                    ),
                    child: Text(
                      k,
                      style: const TextStyle(
                        fontSize: 8.5,
                        fontFamily: 'monospace',
                        color: _Tw.slate700,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ── Champs réutilisables ──
  InputDecoration _decoration(String label, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: const TextStyle(fontSize: 11, color: _Tw.slate500),
      hintStyle: const TextStyle(fontSize: 12, color: _Tw.slate400),
      filled: true,
      fillColor: _Tw.slate50,
      isDense: true,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide:
            BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: HelmPalette.navy700, width: 1.4),
      ),
    );
  }

  Widget _numField({
    required String label,
    required TextEditingController ctrl,
    String? hint,
    String? fieldHint,
    String? suffix,
    ValueChanged<String>? onChanged,
  }) {
    return _textFormField(
      label: label,
      hint: hint,
      ctrl: ctrl,
      fieldHint: fieldHint,
      suffix: suffix,
      onChanged: onChanged,
      keyboardType: const TextInputType.numberWithOptions(),
    );
  }

  Widget _smallNumField(TextEditingController ctrl, {String? hint}) {
    return TextFormField(
      controller: ctrl,
      keyboardType: const TextInputType.numberWithOptions(),
      decoration: _decoration(hint ?? ''),
      style: const TextStyle(fontSize: 12.5),
    );
  }

  Widget _textFormField({
    required String label,
    required TextEditingController ctrl,
    String? hint,
    String? fieldHint,
    String? suffix,
    bool obscure = false,
    TextInputType? keyboardType,
    ValueChanged<String>? onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        TextFormField(
          controller: ctrl,
          obscureText: obscure,
          keyboardType: keyboardType,
          onChanged: onChanged,
          decoration: suffix == null
              ? _decoration(label, hint: hint)
              : _decorationWithSuffix(label, hint, suffix),
        ),
        if (fieldHint != null) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            fieldHint,
            style: TextStyle(
                fontSize: 10, height: 1.3, color: Colors.grey.shade500),
          ),
        ],
      ],
    );
  }

  InputDecoration _decorationWithSuffix(String label, String? hint, String suffix) {
    final InputDecoration d = _decoration(label, hint: hint);
    return d.copyWith(suffix: Text(suffix, style: TextStyle(color: Colors.grey.shade400, fontSize: 12.5)));
  }

  Widget _timeField({
    required String label,
    required TextEditingController ctrl,
    String? hint,
    String? fieldHint,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        InkWell(
          onTap: () => _pickTime(ctrl),
          borderRadius: BorderRadius.circular(12),
          child: TextFormField(
            controller: ctrl,
            readOnly: true,
            decoration: _decoration(label, hint: hint ?? '23:59'),
            style: const TextStyle(fontSize: 13),
          ),
        ),
        if (fieldHint != null) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            fieldHint,
            style: TextStyle(
                fontSize: 10, height: 1.3, color: Colors.grey.shade500),
          ),
        ],
      ],
    );
  }

  Widget _dropdownField({
    required String label,
    required String value,
    required List<MapEntry<String, String>> items,
    required ValueChanged<String> onChanged,
    String? hint,
    String? fieldHint,
  }) {
    final String? helper = fieldHint ?? hint;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label.toUpperCase(), style: _kSectionLabel),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _Tw.slate50,
            borderRadius: BorderRadius.circular(12),
            border:
                Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: value.isEmpty ? null : value,
              isExpanded: true,
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(12),
              icon: const Icon(Icons.expand_more,
                  size: 18, color: _Tw.slate500),
              items: items
                  .map((MapEntry<String, String> e) => DropdownMenuItem<String>(
                        value: e.key,
                        child: Text(e.value,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5)),
                      ))
                  .toList(),
              onChanged: (String? v) => onChanged(v ?? ''),
            ),
          ),
        ),
        if (helper != null) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            helper,
            style: TextStyle(
                fontSize: 10, height: 1.3, color: Colors.grey.shade500),
          ),
        ],
      ],
    );
  }

  Widget _channelBox({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    Widget? customIcon,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: _Tw.slate50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _Tw.slate200),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              value ? Icons.check_box : Icons.check_box_outline_blank,
              size: 18,
              color: value ? _Tw.indigo600 : Colors.grey.shade400,
            ),
            const SizedBox(width: 10),
            // ⭐ 2026-12-12 — icône officielle SVG (WhatsApp…) si fournie.
            if (customIcon != null)
              customIcon
            else
              Icon(icon, size: 18, color: _Tw.slate600),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: _Tw.slate700,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                        fontSize: 10, color: Colors.grey.shade500),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const TextStyle _kSectionLabel = TextStyle(
  fontSize: 10,
  fontWeight: FontWeight.w700,
  letterSpacing: 0.4,
  color: _Tw.slate600,
);

/// Carte de section paramètres — header coloré + corps (SettingsCard web).
class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.description,
    required this.child,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _Tw.slate200),
        boxShadow: HelmPalette.cardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[_Tw.slate50, Colors.white],
              ),
              border: Border(bottom: BorderSide(color: _Tw.slate100)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 20, color: iconColor),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _Tw.slate900,
                        ),
                      ),
                      if (description.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          description,
                          style: TextStyle(
                              fontSize: 10.5,
                              height: 1.3,
                              color: Colors.grey.shade500),
                        ),
                      ],
                    ],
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

/// Switch animé — indigo actif (ToggleSwitch web).
class _ToggleSwitch extends StatelessWidget {
  const _ToggleSwitch({
    required this.checked,
    required this.onChanged,
    required this.label,
    this.description,
  });

  final bool checked;
  final ValueChanged<bool> onChanged;
  final String label;
  final String? description;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!checked),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 42,
              height: 24,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: checked ? _Tw.indigo600 : _Tw.slate400,
                borderRadius: BorderRadius.circular(999),
              ),
              child: AnimatedAlign(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                alignment: checked ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _Tw.slate700,
                    ),
                  ),
                  if (description != null) ...<Widget>[
                    const SizedBox(height: 1),
                    Text(
                      description!,
                      style: TextStyle(
                          fontSize: 10.5,
                          height: 1.3,
                          color: Colors.grey.shade500),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Petit bouton bordure (Copier webhook).
class _OutlineSmallButton extends StatelessWidget {
  const _OutlineSmallButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: _Tw.violet200),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: onPressed == null ? Colors.grey.shade400 : _Tw.violet700,
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Feuille « Documentation de l'export comptable » (DocComptabiliteModal web)
// — contenu informatif statique : 7 sections navigables par chips.
// ═══════════════════════════════════════════════════════════════════════════

const List<({String id, String title})> _kDocSections = <({String id, String title})>[
  (id: 'standards', title: 'Standards'),
  (id: 'plan-comptable', title: 'Plan OHADA'),
  (id: 'journaux', title: 'Journaux'),
  (id: 'workflow', title: 'Workflow'),
  (id: 'compatibilite', title: 'Compatibilité'),
  (id: 'mapping', title: 'Mapping'),
  (id: 'exemple-fec', title: 'Exemple FEC'),
];

class _DocComptaSheet extends StatefulWidget {
  const _DocComptaSheet();

  @override
  State<_DocComptaSheet> createState() => _DocComptaSheetState();
}

class _DocComptaSheetState extends State<_DocComptaSheet> {
  String _active = 'standards';

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: _Tw.slate900,
          ),
        ),
      );

  Widget _para(String text) => Text(
        text,
        style: const TextStyle(
            fontSize: 11.5, height: 1.5, color: _Tw.slate700),
      );

  Widget _infoBox(String text, Color bg, Color border, Color fg) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border),
        ),
        child: Text(text,
            style: TextStyle(fontSize: 11, height: 1.5, color: fg)),
      );

  Widget _docTable(List<List<String>> rows) =>   ZoomableTable(  // ⭐ pinch-zoom
    child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _Tw.slate200),
        ),
        child: Column(
          children: <Widget>[
            for (int i = 0; i < rows.length; i++)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: i == 0 ? _Tw.slate100 : Colors.white,
                  border: i > 0
                      ? const Border(top: BorderSide(color: _Tw.slate100))
                      : null,
                ),
                child: Row(
                  children: <Widget>[
                    for (int j = 0; j < rows[i].length; j++)
                      Expanded(
                        flex: j == 0 ? 2 : 3,
                        child: Text(
                          rows[i][j],
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1.35,
                            fontWeight: i == 0
                                ? FontWeight.w800
                                : (j == 0
                                    ? FontWeight.w700
                                    : FontWeight.w400),
                            color: i == 0 ? _Tw.slate700 : _Tw.slate700,
                            fontFamily: i == 0 ? null : 'monospace',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
  );

  Widget _buildContent() {
    switch (_active) {
      case 'standards':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('1. FEC (Fichier d\u2019Écritures Comptables) — France'),
            _para(
                'Le FEC est le format normalisé imposé par l\u2019administration fiscale '
                'française depuis 2014 (article A.47 A-1 du LPF). Tout logiciel comptable '
                'doit pouvoir générer un FEC pour un contrôle fiscal. Academia Helm peut '
                'générer un FEC directement exportable vers : Sage 100, Ciel Compta, '
                'EBP Compta, Pennylane, Yooz, Dex.'),
            const SizedBox(height: 6),
            _infoBox(
                'Format : fichier .txt encodé en UTF-8, séparateur |, 18 colonnes '
                'obligatoires.',
                _Tw.slate50, _Tw.slate200, _Tw.slate700),
            const SizedBox(height: 12),
            _sectionTitle('2. Référentiel OHADA — Bénin et Afrique francophone'),
            _para(
                'Le Bénin applique le SYSCOHADA (Système Comptable OHADA), qui définit '
                'le plan comptable OHADA et le format des états financiers annuels. '
                'Academia Helm utilise nativement ce référentiel : Sage OHADA (Bénin), '
                'Compta Bénin et tous les logiciels compatibles OHADA.'),
            const SizedBox(height: 6),
            _infoBox(
                'Export OHADA : fichier .csv ou .xlsx conforme au format SYSCOHADA, '
                'séparateur ;.',
                _Tw.slate50, _Tw.slate200, _Tw.slate700),
            const SizedBox(height: 12),
            _sectionTitle('3. Format universel CSV/Excel'),
            _para(
                'Pour les logiciels qui ne supportent ni FEC ni OHADA, Academia Helm '
                'propose un export CSV universel avec mapping de colonnes configurable. '
                'L\u2019utilisateur peut télécharger le modèle d\u2019import de son logiciel '
                'comptable, puis mapper les colonnes Academia Helm vers les colonnes '
                'attendues.'),
          ],
        );
      case 'plan-comptable':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('Plan comptable OHADA pré-mappé'),
            _para(
                'Academia Helm propose un plan comptable OHADA pré-mappé par défaut '
                'pour les écoles :'),
            const SizedBox(height: 8),
            _docTable(const <List<String>>[
              <String>['Classe', 'Compte', 'Intitulé'],
              <String>['4', '411000', 'Élèves — Créances scolaires'],
              <String>['4', '419000', 'Élèves — Avances reçues'],
              <String>['4', '401000', 'Fournisseurs'],
              <String>['5', '521000', 'Banque — Compte courant'],
              <String>['5', '571000', 'Caisse principale'],
              <String>['5', '572000', 'Caisse secondaire'],
              <String>['6', '601000', 'Achats de fournitures scolaires'],
              <String>['6', '605000', 'Achats de matériel pédagogique'],
              <String>['6', '613000', 'Loyers payés'],
              <String>['6', '614000', 'Entretien et réparations'],
              <String>['6', '615000', 'Frais de conservation (eau, électricité)'],
              <String>['6', '621000', 'Transport du personnel'],
              <String>['6', '625000', 'Frais de réception'],
              <String>['6', '631000', 'Frais financiers (commissions Fedapay)'],
            ]),
          ],
        );
      case 'journaux':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('Journaux comptables'),
            _para('Academia Helm génère 4 journaux comptables distincts :'),
            const SizedBox(height: 8),
            _infoBox('JVT — Journal des ventes : tous les encaissements de frais '
                'scolaires.', _Tw.blue50, _Tw.blue200, _Tw.blue700),
            const SizedBox(height: 6),
            _infoBox('JAC — Journal des achats : toutes les dépenses approuvées.',
                _Tw.rose50, _Tw.rose200, _Tw.rose700),
            const SizedBox(height: 6),
            _infoBox('JQC — Journal de caisse : mouvements d\u2019espèces '
                '(multi-caisses).', _Tw.emerald50, _Tw.emerald200, _Tw.emerald700),
            const SizedBox(height: 6),
            _infoBox('JQB — Journal de banque : mouvements Mobile Money, Fedapay, '
                'virements.', _Tw.violet50, _Tw.violet200, _Tw.violet700),
            const SizedBox(height: 8),
            _para(
                'Chaque écriture porte le numéro de pièce, la date, le code journal, '
                'le compte général OHADA, le compte tiers, le libellé et les montants '
                'débit/crédit.'),
          ],
        );
      case 'workflow':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('Export manuel (à la demande)'),
            _para(
                '1. Finance → Rapports financiers → Bilan périodique\n'
                '2. Sélectionnez la période (date de début + date de fin)\n'
                '3. Cliquez sur « Export comptable » (bouton violet)\n'
                '4. Choisissez le format : FEC, OHADA ou CSV universel\n'
                '5. Le fichier se télécharge automatiquement\n'
                '6. Importez-le dans votre logiciel comptable via « Importer un FEC » '
                'ou « Importer des écritures »'),
            const SizedBox(height: 12),
            _sectionTitle('Export automatique mensuel'),
            _para(
                'Configurable dans Paramètres → Finance → Export comptable automatique : '
                'activation, choix du format (FEC, OHADA, CSV), choix du jour du mois '
                '(ex : le 5 du mois suivant), choix du destinataire (email du comptable). '
                'L\u2019export automatique envoie le fichier à l\u2019expert-comptable sans '
                'intervention manuelle, le jour configuré chaque mois.'),
            const SizedBox(height: 12),
            _sectionTitle('API REST (pour intégration sur-mesure)'),
            _para(
                'Pour les établissements qui ont un système comptable maison :'),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _Tw.slate900,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                      'GET /api/finance/exports/compta/fec?dateFrom=...&dateTo=...',
                      style: TextStyle(
                          fontSize: 10,
                          fontFamily: 'monospace',
                          color: _Tw.slate100)),
                  SizedBox(height: 4),
                  Text(
                      'GET /api/finance/exports/compta/ohada?dateFrom=...&dateTo=...',
                      style: TextStyle(
                          fontSize: 10,
                          fontFamily: 'monospace',
                          color: _Tw.slate100)),
                  SizedBox(height: 4),
                  Text(
                      'GET /api/finance/exports/compta/csv?dateFrom=...&dateTo=...',
                      style: TextStyle(
                          fontSize: 10,
                          fontFamily: 'monospace',
                          color: _Tw.slate100)),
                ],
              ),
            ),
          ],
        );
      case 'compatibilite':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('Compatibilité par logiciel'),
            _para(
                'Tableau de compatibilité des principaux logiciels comptables :'),
            const SizedBox(height: 8),
            _docTable(const <List<String>>[
              <String>['Logiciel', 'Format d\u2019import', 'Statut'],
              <String>['Sage 100 (France)', 'FEC, CSV', '✅ Natif'],
              <String>['Sage OHADA (Bénin)', 'CSV OHADA', '✅ Natif'],
              <String>['Ciel Compta', 'FEC, CSV', '✅ Natif'],
              <String>['EBP Compta', 'FEC, CSV', '✅ Natif'],
              <String>['QuickBooks', 'CSV, Excel', '✅ Via mapping'],
              <String>['Pennylane', 'FEC, CSV', '✅ Natif'],
              <String>['Yooz', 'CSV, FEC', '✅ Natif'],
              <String>['Odoo', 'CSV, FEC (module)', '✅ Natif'],
              <String>['Dex', 'FEC', '✅ Natif'],
              <String>['Compta Bénin', 'CSV', '✅ Via mapping'],
              <String>['Xero', 'CSV', '✅ Via mapping'],
              <String>['Free Acomba', 'CSV', '✅ Via mapping'],
            ]),
          ],
        );
      case 'mapping':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('Mapping des comptes'),
            _para(
                'Le mapping entre les catégories d\u2019Academia Helm et les comptes '
                'OHADA est configurable par établissement dans Dépenses → Catégories → '
                'Modifier → Compte OHADA.'),
            const SizedBox(height: 8),
            _docTable(const <List<String>>[
              <String>['Transaction', 'Débit (OHADA)', 'Crédit (OHADA)'],
              <String>['Encaissement espèces (scolarité)', '571 — Caisse',
                '7061 — Scolarité'],
              <String>['Encaissement Mobile Money', '521 — Banque',
                '7061 — Scolarité'],
              <String>['Encaissement Fedapay (commission)',
                '521 — Banque (net) + 631', '7061 — Scolarité (brut)'],
              <String>['Annulation (reversal)', '7061 — Scolarité',
                '571 — Caisse (ou 521)'],
              <String>['Dépense approuvée (fournisseur)', '60x — Achat (catégorie)',
                '401 — Fournisseur'],
              <String>['Paiement fournisseur', '401 — Fournisseur',
                '521 — Banque (ou 571)'],
              <String>['Transfert inter-caisses', '572 — Caisse secondaire',
                '571 — Caisse principale'],
            ]),
          ],
        );
      case 'exemple-fec':
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('Exemple de fichier FEC'),
            _para('Exemple de fichier FEC généré par Academia Helm (extrait) :'),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _Tw.slate900,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'JournalCode|JournalLib|EcritureNum|EcritureDate|CompteNum|'
                      'CompteLib|CompAuxNum|CompAuxLib|PieceRef|PieceDate|EcritureLib|'
                      'Debit|Credit|EcritureLet|DateLet|ValidDate|Montantdevise|Idevise',
                      style: TextStyle(
                          fontSize: 8.5,
                          fontFamily: 'monospace',
                          color: _Tw.slate100)),
                    SizedBox(height: 4),
                    Text(
                      'JQC|Journal de caisse|00000001|20260105|571000|Caisse '
                      'principale|||REC-2026-0001|20260105|Encaissement - Marie '
                      'AKOVI|75000,00|0,00|||20260105|0,00|XOF',
                      style: TextStyle(
                          fontSize: 8.5,
                          fontFamily: 'monospace',
                          color: _Tw.slate100)),
                    SizedBox(height: 4),
                    Text(
                      'JQC|Journal de caisse|00000002|20260105|411000|Élèves - '
                      'Créances|ELE-001|Marie AKOVI|REC-2026-0001|20260105|Scolarité '
                      '- Marie AKOVI|0,00|75000,00|||20260105|0,00|XOF',
                      style: TextStyle(
                          fontSize: 8.5,
                          fontFamily: 'monospace',
                          color: _Tw.slate100)),
                    SizedBox(height: 4),
                    Text(
                      'JAC|Journal des achats|00000003|20260108|605000|Achats matériel '
                      'pédagogique|||FAC-FOURN-001|20260108|Achat 50 '
                      'cahiers|25000,00|0,00|||20260108|0,00|XOF',
                      style: TextStyle(
                          fontSize: 8.5,
                          fontFamily: 'monospace',
                          color: _Tw.slate100)),
                    SizedBox(height: 4),
                    Text(
                      'JAC|Journal des achats|00000004|20260108|401000|Fournisseurs|'
                      'FOU-001|Librairie Central|FAC-FOURN-001|20260108|Achat 50 '
                      'cahiers|0,00|25000,00|||20260108|0,00|XOF',
                      style: TextStyle(
                          fontSize: 8.5,
                          fontFamily: 'monospace',
                          color: _Tw.slate100)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            _para(
                'Chaque opération génère 2 lignes d\u2019écriture (débit + crédit) — '
                'double entrée conforme au plan comptable.'),
          ],
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: padBottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.9,
        maxChildSize: 0.95,
        minChildSize: 0.5,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: _Tw.slate300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(
                    children: <Widget>[
                      const Expanded(
                        child: Text(
                          'Documentation de l\u2019export comptable',
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy900),
                        ),
                      ),
                      InkWell(
                        onTap: () => Navigator.of(ctx).pop(),
                        child: const Icon(Icons.close,
                            size: 20, color: _Tw.slate500),
                      ),
                    ],
                  ),
                ),
                // Chips de sections (navigation par onglets du modal web).
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _kDocSections.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (BuildContext c, int i) {
                      final ({String id, String title}) s = _kDocSections[i];
                      final bool active = s.id == _active;
                      return InkWell(
                        onTap: () => setState(() => _active = s.id),
                        borderRadius: BorderRadius.circular(18),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: active
                                ? HelmPalette.navySite
                                : _Tw.slate100,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Text(
                            s.title,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: active ? Colors.white : _Tw.slate700,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const Divider(height: 16, color: _Tw.slate100),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: _buildContent(),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes endpoints NestJS que la web-app (sans /api)
// ═══════════════════════════════════════════════════════════════════════════
class _SettingsRepository {
  _SettingsRepository(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get dio {
    final Dio? d = _dio;
    if (d == null) {
      throw StateError('Dio non attaché au repository des paramètres');
    }
    return d;
  }

  // GET /finance/settings
  Future<Map<String, dynamic>?> getSettings() => _get('/finance/settings');

  // PATCH /finance/settings
  Future<({bool ok, String error})> updateSettings(Map<String, dynamic> body) =>
      _mutate('/finance/settings', method: 'PATCH', body: body);

  // GET /finance/settings/history
  Future<List<dynamic>?> getSettingsHistory() async {
    final dynamic data = await _getRaw('/finance/settings/history');
    return data is List ? data : null;
  }

  // GET /finance/settings/orion-alerts
  Future<Map<String, dynamic>?> getSettingsOrionAlerts() =>
      _get('/finance/settings/orion-alerts');

  // POST /finance/settings/send-compta-export → {success, message}
  Future<({bool ok, String message})> sendComptaExportTest() async {
    try {
      final Response<dynamic> res =
          await dio.post<dynamic>('/finance/settings/send-compta-export');
      final dynamic data = res.data;
      bool success = false;
      String message = '';
      if (data is Map<String, dynamic>) {
        success = _b(data['success']);
        message = _s(data['message']);
      }
      return (ok: success, message: message);
    } catch (e) {
      return (ok: false, message: messageOf(e));
    }
  }

  // GET /finance/payment-config
  Future<Map<String, dynamic>?> getPaymentConfig() =>
      _get('/finance/payment-config');

  // POST /finance/payment-config
  Future<({bool ok, String error})> savePaymentConfig(
          Map<String, dynamic> body) =>
      _mutate('/finance/payment-config', method: 'POST', body: body);

  static String messageOf(Object e) {
    if (e is DioException) {
      final dynamic data = e.response?.data;
      if (data is Map<String, dynamic>) {
        final dynamic msg = data['message'] ?? data['error'];
        if (msg is List && msg.isNotEmpty) return msg.first.toString();
        if (msg != null && '$msg'.isNotEmpty) return '$msg';
      }
      return 'Erreur réseau (${e.response?.statusCode ?? 'connexion'}) — vérifiez la connexion puis réessayez.';
    }
    return 'Une erreur inattendue est survenue.';
  }

  // ── Bas niveau ──
  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res =
          await dio.get<dynamic>(path, queryParameters: _clean(query));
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

  Future<({bool ok, String error})> _mutate(
    String path, {
    required String method,
    Map<String, dynamic>? body,
  }) async {
    try {
      switch (method) {
        case 'POST':
          await dio.post<dynamic>(path, data: body);
        case 'PATCH':
          await dio.patch<dynamic>(path, data: body);
        default:
          await dio.post<dynamic>(path, data: body);
      }
      return (ok: true, error: '');
    } catch (e) {
      return (ok: false, error: messageOf(e));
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

// ═══════════════════════════════════════════════════════════════════════════
// Modèles privés (parsing JSON tolérant)
// ═══════════════════════════════════════════════════════════════════════════

/// Bandeau ORION (GET /finance/settings/orion-alerts)
/// → {status, stats: {critical, warning, info, total}, alerts: [...]}. 
class _OrionSettings {
  final String status;
  final int critical;
  final int warning;
  final int info;
  final int total;
  final List<_OrionItem> alerts;

  const _OrionSettings({
    required this.status,
    required this.critical,
    required this.warning,
    required this.info,
    required this.total,
    required this.alerts,
  });

  factory _OrionSettings.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> stats = json['stats'] is Map<String, dynamic>
        ? json['stats'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final dynamic rawAlerts = json['alerts'];
    return _OrionSettings(
      status: _s(json['status']),
      critical: _i(stats['critical']) ?? 0,
      warning: _i(stats['warning']) ?? 0,
      info: _i(stats['info']) ?? 0,
      total: _i(stats['total']) ?? 0,
      alerts: rawAlerts is List
          ? rawAlerts
              .whereType<Map<String, dynamic>>()
              .map(_OrionItem.fromJson)
              .toList()
          : const <_OrionItem>[],
    );
  }
}

class _OrionItem {
  final String severity;
  final String message;
  final String date;
  final String performedBy;

  const _OrionItem({
    required this.severity,
    required this.message,
    required this.date,
    required this.performedBy,
  });

  factory _OrionItem.fromJson(Map<String, dynamic> json) => _OrionItem(
        severity: _s(json['severity']),
        message: _s(json['message']),
        date: _s(json['date']),
        performedBy: _s(json['performedBy']),
      );
}

/// Entrée d'audit (GET /finance/settings/history).
class _HistoryItem {
  final String id;
  final String action;
  final String performedByName;
  final String performedByRole;
  final String performedAt;
  final List<_OrionItem> criticalChanges;
  final List<String> changedKeys;

  const _HistoryItem({
    required this.id,
    required this.action,
    required this.performedByName,
    required this.performedByRole,
    required this.performedAt,
    required this.criticalChanges,
    required this.changedKeys,
  });

  static List<_HistoryItem> listFrom(dynamic data) {
    final List<dynamic> list =
        data is List ? data : (data is Map ? data['data'] as List<dynamic>? ?? const <dynamic>[] : const <dynamic>[]);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_HistoryItem.fromJson)
        .toList();
  }

  factory _HistoryItem.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> performer =
        json['performedBy'] is Map<String, dynamic>
            ? json['performedBy'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final dynamic changes = json['criticalChanges'];
    final dynamic newValue = json['newValue'];
    final List<String> keys = <String>[];
    if (newValue is Map) {
      newValue.forEach((dynamic k, dynamic v) {
        final String key = '$k';
        if (key != 'fedapaySecretKeyUpdated') keys.add(key);
      });
    }
    return _HistoryItem(
      id: _s(json['id']),
      action: _s(json['action']),
      performedByName: _s(performer['name']),
      performedByRole: _s(performer['role']),
      performedAt: _s(json['performedAt']),
      criticalChanges: changes is List
          ? changes
              .whereType<Map<String, dynamic>>()
              .map(_OrionItem.fromJson)
              .toList()
          : const <_OrionItem>[],
      changedKeys: keys,
    );
  }
}

// ── Helpers de parsing tolérant ──
String _s(dynamic v) => v is String ? v : (v == null ? '' : '$v');

int? _i(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

bool _b(dynamic v, {bool def = false}) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final String s = v.toLowerCase();
    if (s == 'true' || s == '1') return true;
    if (s == 'false' || s == '0') return false;
  }
  return def;
}
