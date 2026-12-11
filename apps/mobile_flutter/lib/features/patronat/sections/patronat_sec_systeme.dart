import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../patronat_permissions.dart';
import '../patronat_repository.dart';
import '../patronat_shell.dart';

// ═══════════════════════════════════════════════════════════════════════════
// SECTION SYSTÈME — PARAMÈTRES ACADÉMIA FEDERIS
// RÉPLIQUE MOBILE 100 % FIDÈLE de la page web
//   ⇔ apps/web-app/src/components/federis/FederisSettingsPage.tsx
// (route /settings — accessible COORDONNATEUR + TRESORIER via
//  canAccessPatronatRoute('/settings') ; écritures gated par
//  canWritePatronat(role, 'billing') — même périmètre que le web).
//
// Onglets répliqués (même ordre / mêmes libellés français que le web) :
//   1. « Identité & Logo »        — GET identity() + PATCH updateIdentity()
//      (nom*, sigle, email, téléphone, adresse, site web, logo préservé,
//      badges orgLevel / pays — mêmes messages de validation que le web).
//   2. « Matricule & Anonymat »   — matriculeSettings() +
//      updateMatriculeSettings({format}) : format actuel / défaut, éditeur
//      avec jetons cliquables, validation {SEQ}, aperçu local (même moteur
//      de jetons : EXAM→BAC26, EXAMTYPE→BAC, ANNEE, ANNEE2, SEQ:n, PATRONAT).
//   3. « Règles de calcul »       — gradingRules() (GradingRule) +
//      updateGradingRule(examType, {passMark}) + deleteGradingRule(examType)
//      AVEC dialogue de confirmation — parsing des nombres à la française.
//   4. « Abonnement & paiement »  — subscription() (PatronatSubscription) :
//      plan, statut (Actif / Paiement requis / Expiré), montant F CFA,
//      échéance, CTA renouvellement.
//   5. « Audit logs »             — auditLogs() : 30 dernières actions
//      (action humanisée, date fr-FR, ressource, auteur si présent).
//
// Non répliqué du web (limites du repository mobile, documentées) :
//   - onglet « Années Scolaires » (service settingsService distinct) ;
//   - onglet « Équipe & Comptes » (redirection web — page mobile dédiée) ;
//   - quotas + historique de factures (absents du modèle
//     PatronatSubscription) ;
//   - champ rescueMark / averageModel des règles (absents du modèle
//     GradingRule) ;
//   - téléversement du logo via ImagePicker (aucun endpoint média dans le
//     repository mobile) — le logo existant est affiché et préservé au PATCH.
//
// Résilience : try/catch partout, états de chargement (skelettes), états
// vides, dialogues de confirmation, retours SnackBar + bandeaux succès/erreur
// identiques aux messages web.
// ═══════════════════════════════════════════════════════════════════════════

// ─── Constantes & helpers partagés (chaînes EXACTES du web) ─────────────────

/// Validation email — même regex que handleSaveIdentity web.
const RegExp _kEmailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// Statuts d'abonnement — même map que SUBSCRIPTION_STATUS_LABELS web.
const Map<String, String> _kSubscriptionStatusLabels = <String, String>{
  'ACTIVE': 'Actif',
  'PENDING_PAYMENT': 'Paiement requis',
  'EXPIRED': 'Expiré',
};

/// (fond, texte) par statut — équivalent bg-green-100/text-green-800 etc.
const Map<String, List<Color>> _kSubscriptionStatusColors =
    <String, List<Color>>{
  'ACTIVE': <Color>[Color(0xFFDCFCE7), Color(0xFF166534)],
  'PENDING_PAYMENT': <Color>[Color(0xFFFEF3C7), Color(0xFF92400E)],
  'EXPIRED': <Color>[Color(0xFFFEE2E2), Color(0xFFB91C1C)],
};

List<Color> _subscriptionColors(String? status) =>
    _kSubscriptionStatusColors[status ?? ''] ??
    const <Color>[Color(0xFFF3F4F6), Color(0xFF4B5563)];

String _subscriptionLabel(String? status) {
  final String key = status ?? '';
  return _kSubscriptionStatusLabels[key] ?? (key.isEmpty ? '—' : key);
}

/// Libellé du plan — même règle que la page web
/// (INSTITUTION → « Institution », sinon « Essentiel »).
String _planLabel(String? plan) => plan == 'INSTITUTION' ? 'Institution' : 'Essentiel';

/// Libellé d'un type d'examen (CEP | BEPC | BAC | CAP — interface web).
String _examTypeLabel(String examType) {
  switch (examType.toUpperCase()) {
    case 'CEP':
      return 'CEP';
    case 'BEPC':
      return 'BEPC';
    case 'BAC':
    case 'BACCALAUREAT':
      return 'BAC';
    case 'CAP':
      return 'CAP';
    default:
      return examType;
  }
}

/// Formattage fr-FR des entiers (équivalent toLocaleString('fr-FR')).
String _formatFr(num v) {
  final bool negative = v < 0;
  final String digits = v.abs().round().toString();
  final StringBuffer out = StringBuffer(negative ? '-' : '');
  for (int i = 0; i < digits.length; i++) {
    out.write(digits[i]);
    final int remain = digits.length - i - 1;
    if (remain > 0 && remain % 3 == 0) out.write(' ');
  }
  return out.toString();
}

/// Nombre à la française (10 → « 10 », 9.5 → « 9,5 ») — même rendu que
/// String(x).replace('.', ',') web.
String _frNum(num v) {
  final double d = v.toDouble();
  if (d == d.roundToDouble()) return _formatFr(d.round());
  final String s = d
      .toStringAsFixed(2)
      .replaceAll(RegExp(r'0+$'), '')
      .replaceAll(RegExp(r'\.$'), '');
  return s.replaceAll('.', ',');
}

/// Date fr-FR (dd/mm/yyyy) — équivalent toLocaleDateString('fr-FR').
String _formatDateFr(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  final String dd = d.day.toString().padLeft(2, '0');
  final String mm = d.month.toString().padLeft(2, '0');
  return '$dd/$mm/${d.year}';
}

/// Date + heure fr-FR — équivalent toLocaleString('fr-FR') (audit).
String _formatDateTimeFr(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  final String dd = d.day.toString().padLeft(2, '0');
  final String mm = d.month.toString().padLeft(2, '0');
  final String hh = d.hour.toString().padLeft(2, '0');
  final String mi = d.minute.toString().padLeft(2, '0');
  return '$dd/$mm/${d.year} à $hh:$mi';
}

/// Extraction du message d'erreur API (err.response.data.message web).
String _dioMessage(Object error, String fallback) {
  if (error is DioException) {
    final dynamic data = error.response?.data;
    if (data is Map) {
      final dynamic msg = data['message'];
      if (msg is List && msg.isNotEmpty) {
        return msg.map((dynamic e) => e.toString()).join(' ');
      }
      if (msg is String && msg.trim().isNotEmpty) return msg;
    }
  }
  return fallback;
}

void _showToast(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message, style: const TextStyle(fontSize: 12.5)),
      behavior: SnackBarBehavior.floating,
      backgroundColor: error ? const Color(0xFFB91C1C) : kFederisNavy900,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ));
}

/// Aperçu local du matricule — MÊME moteur de jetons que le backend/web.
String _matriculePreview(String draft, String defaultFormat) {
  final String trimmed = draft.trim();
  final String format = trimmed.isNotEmpty
      ? trimmed
      : (defaultFormat.isNotEmpty ? defaultFormat : '{EXAM}-{ANNEE}-{SEQ:5}');
  final String year = DateTime.now().year.toString();
  return format.replaceAllMapped(
    RegExp(r'\{(EXAM|EXAMTYPE|ANNEE|ANNEE2|SEQ(?::\d+)?|PATRONAT)\}'),
    (RegExpMatch m) {
      final String token = m.group(1)!;
      switch (token) {
        case 'EXAM':
          return 'BAC26';
        case 'EXAMTYPE':
          return 'BAC';
        case 'ANNEE':
          return year;
        case 'ANNEE2':
          return year.length >= 2 ? year.substring(year.length - 2) : year;
        case 'PATRONAT':
          return 'PNEPB';
        default:
          // {SEQ} ou {SEQ:n} — candidat n° 42 (comme l'aperçu web).
          if (token.startsWith('SEQ:')) {
            final int? width = int.tryParse(token.substring(4));
            if (width != null && width > 0) return '42'.padLeft(width, '0');
          }
          return '42';
      }
    },
  );
}

/// Validation locale — le jeton {SEQ} (ou {SEQ:n}) est obligatoire
/// (vide = format par défaut, comme le web).
bool _matriculeValid(String draft) {
  final String t = draft.trim();
  return t.isEmpty || RegExp(r'\{SEQ(:\d+)?\}').hasMatch(t);
}

/// Message de validation du jeton {SEQ} — texte web identique.
const String _kSeqError =
    'Le jeton {SEQ} (ou {SEQ:n}) est obligatoire pour garantir l\u2019unicité des matricules.';

// ─── Widgets UI partagés ─────────────────────────────────────────────────────

Widget _skeletonBox(double height) => Container(
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(8),
      ),
    );

Widget _badge(String label, Color bg, Color fg, {double fontSize = 10}) =>
    Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(label,
          style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              color: fg,
              letterSpacing: 0.3)),
    );

Widget _panel({String title = '', required List<Widget> children}) =>
    Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (title.isNotEmpty) ...<Widget>[
            Text(title,
                style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF111827))),
            const SizedBox(height: 10),
          ],
          ...children,
        ],
      ),
    );

Widget _kvRow(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(label,
                style:
                    const TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
          ),
          Text(value,
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF111827))),
        ],
      ),
    );

/// Bandeau succès (vert) / erreur (rouge) — équivalent des encarts
/// bg-green-50 / bg-red-50 avec icône CheckCircle / AlertCircle du web.
Widget _noticeBanner(String message, {required bool error}) => Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: error ? const Color(0xFFFEF2F2) : const Color(0xFFF0FDF4),
        border: Border.all(
            color: error ? const Color(0xFFFECACA) : const Color(0xFFBBF7D0)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            error ? Icons.error_outline : Icons.check_circle_outline,
            size: 18,
            color: error ? const Color(0xFFDC2626) : const Color(0xFF16A34A),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message,
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: error
                        ? const Color(0xFFB91C1C)
                        : const Color(0xFF166534))),
          ),
        ],
      ),
    );

/// Champ de formulaire — même rendu que les inputs web (label, hint,
/// message d'erreur rouge, texte d'aide gris).
Widget _textField({
  required String label,
  required TextEditingController controller,
  String? hint,
  String? error,
  String? helper,
  bool enabled = true,
  TextInputType? keyboardType,
  bool mono = false,
  int? maxLength,
  void Function(String)? onChanged,
}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      Text(label,
          style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF374151))),
      const SizedBox(height: 6),
      TextField(
        controller: controller,
        enabled: enabled,
        keyboardType: keyboardType,
        maxLength: maxLength,
        onChanged: onChanged,
        style: TextStyle(
          fontSize: 13,
          fontWeight: mono ? FontWeight.w700 : FontWeight.w500,
          fontFamily: mono ? 'monospace' : null,
          color: const Color(0xFF111827),
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle:
              const TextStyle(fontSize: 12.5, color: Color(0xFF9CA3AF)),
          counterText: '',
          isDense: true,
          filled: true,
          fillColor: enabled ? Colors.white : const Color(0xFFF9FAFB),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(9),
            borderSide: BorderSide(
                color: error != null
                    ? const Color(0xFFF87171)
                    : const Color(0xFFD1D5DB)),
          ),
          disabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(9),
            borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(9),
            borderSide: BorderSide(
                color: error != null
                    ? const Color(0xFFDC2626)
                    : kFederisNavy900,
                width: 1.4),
          ),
        ),
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(error,
              style:
                  const TextStyle(fontSize: 11, color: Color(0xFFDC2626))),
        ),
      if (helper != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(helper,
              style:
                  const TextStyle(fontSize: 10, color: Color(0xFF9CA3AF))),
        ),
    ],
  );
}

/// Bouton primaire navy — équivalent bg-blue-700 text-white web.
Widget _primaryButton({
  required String label,
  required VoidCallback? onPressed,
  bool busy = false,
  Color color = kFederisNavy900,
  IconData? icon,
}) {
  return SizedBox(
    width: double.infinity,
    height: 44,
    child: ElevatedButton(
      onPressed: busy ? null : onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: color,
        foregroundColor: color == kFederisGold500
            ? kFederisNavy900
            : Colors.white,
        disabledBackgroundColor: color.withValues(alpha: 0.55),
        elevation: 0,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (busy) ...<Widget>[
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ] else if (icon != null) ...<Widget>[Icon(icon, size: 16)],
          const SizedBox(width: 8),
          Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    ),
  );
}

Widget _sectionTitle(String title, {String? subtitle}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title,
            style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: Color(0xFF111827))),
        if (subtitle != null) ...<Widget>[
          const SizedBox(height: 4),
          Text(subtitle,
              style: const TextStyle(
                  fontSize: 11.5, color: Color(0xFF6B7280), height: 1.4)),
        ],
      ],
    );

// ═══════════════════════════════════════════════════════════════════════════
// SECTION PUBLIQUE — PARAMÈTRES (réplique FederisSettingsPage.tsx)
// ═══════════════════════════════════════════════════════════════════════════

class PatronatSettingsSection extends ConsumerStatefulWidget {
  const PatronatSettingsSection({super.key});

  @override
  ConsumerState<PatronatSettingsSection> createState() =>
      _PatronatSettingsSectionState();
}

class _PatronatSettingsSectionState
    extends ConsumerState<PatronatSettingsSection>
    with SingleTickerProviderStateMixin {
  PatronatRepository? _repo;
  PatronatProfile? _profile;
  bool _loading = true;
  late final TabController _tabs;

  /// Mêmes libellés d'onglets que le web (ordre web conservé, sans les
  /// onglets « Années Scolaires » / « Équipe & Comptes » — voir en-tête).
  static const List<String> _tabLabels = <String>[
    'Identité & Logo',
    'Matricule & Anonymat',
    'Règles de calcul',
    'Abonnement & paiement',
    'Audit logs',
  ];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: _tabLabels.length, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    try {
      final PatronatProfile? profile = await _repo!.profile();
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// Écritures paramètres — même périmètre que l'accès web /settings
  /// (COORDONNATEUR + TRESORIER) via canWritePatronat(role, 'billing').
  /// Profil indisponible : le shell a déjà filtré /settings par fonction,
  /// on ne re-bloque pas les formulaires (repli).
  bool get _canWrite =>
      _profile == null || canWritePatronat(_profile!.userRole, 'billing');

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
          child: SizedBox(
        width: 26,
        height: 26,
        child: CircularProgressIndicator(strokeWidth: 2.4),
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const PatronatSectionHeader(
          title: 'Paramètres',
          subtitle:
              'Identité publique, années scolaires, abonnement et traçabilité de votre patronat.',
        ),
        Container(
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
          ),
          child: TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: kFederisNavy900,
            unselectedLabelColor: const Color(0xFF6B7280),
            indicatorColor: kFederisNavy900,
            indicatorWeight: 2.5,
            indicatorSize: TabBarIndicatorSize.label,
            dividerColor: Colors.transparent,
            labelStyle:
                const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
            unselectedLabelStyle: const TextStyle(
                fontSize: 12.5, fontWeight: FontWeight.w600),
            tabs: <Widget>[
              for (final String label in _tabLabels) Tab(text: label),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: <Widget>[
              _IdentityTab(canWrite: _canWrite),
              _MatriculeTab(canWrite: _canWrite),
              _GradingTab(canWrite: _canWrite),
              const _SubscriptionTab(),
              const _AuditTab(),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 1 — IDENTITÉ & LOGO (GET identity() + PATCH updateIdentity())
// ═══════════════════════════════════════════════════════════════════════════

class _IdentityTab extends ConsumerStatefulWidget {
  const _IdentityTab({required this.canWrite});
  final bool canWrite;

  @override
  ConsumerState<_IdentityTab> createState() => _IdentityTabState();
}

class _IdentityTabState extends ConsumerState<_IdentityTab> {
  PatronatRepository? _repo;
  Map<String, dynamic>? _identity;
  bool _loading = true;
  bool _saving = false;
  Map<String, String> _errors = const <String, String>{};
  String? _notice;
  String? _submitError;

  final TextEditingController _nameC = TextEditingController();
  final TextEditingController _abbrC = TextEditingController();
  final TextEditingController _emailC = TextEditingController();
  final TextEditingController _phoneC = TextEditingController();
  final TextEditingController _addressC = TextEditingController();
  final TextEditingController _websiteC = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameC.dispose();
    _abbrC.dispose();
    _emailC.dispose();
    _phoneC.dispose();
    _addressC.dispose();
    _websiteC.dispose();
    super.dispose();
  }

  void _fillControllers(Map<String, dynamic> id) {
    _nameC.text = sOf(id['name']) ?? '';
    _abbrC.text = sOf(id['abbreviation']) ?? '';
    _emailC.text = sOf(id['primaryEmail']) ?? '';
    _phoneC.text = sOf(id['primaryPhone']) ?? '';
    _addressC.text = sOf(id['address']) ?? '';
    _websiteC.text = sOf(id['website']) ?? '';
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    try {
      final Map<String, dynamic>? id = await _repo!.identity();
      if (!mounted) return;
      setState(() {
        _identity = id;
        _loading = false;
        _errors = const <String, String>{};
      });
      if (id != null) _fillControllers(id);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _identity = null;
        _loading = false;
      });
    }
  }

  /// PATCH — même payload conditionnel que handleSaveIdentity web.
  Future<void> _save() async {
    final Map<String, dynamic>? id = _identity;
    if (id == null || _saving) return;
    final String name = _nameC.text.trim();
    final String email = _emailC.text.trim();
    final Map<String, String> errs = <String, String>{};
    if (name.length < 2) {
      errs['name'] = 'Le nom du patronat est requis (2 caractères minimum)';
    }
    if (email.isNotEmpty && !_kEmailPattern.hasMatch(email)) {
      errs['primaryEmail'] = 'Adresse électronique invalide';
    }
    setState(() => _errors = errs);
    if (errs.isNotEmpty) return;

    setState(() {
      _saving = true;
      _notice = null;
      _submitError = null;
    });
    try {
      await _repo!.updateIdentity(<String, dynamic>{
        'name': name,
        'abbreviation': _abbrC.text.trim().isEmpty
            ? null
            : _abbrC.text.trim(),
        'logo': id['logo'],
        'primaryEmail': email.isEmpty ? null : email.toLowerCase(),
        'primaryPhone':
            _phoneC.text.trim().isEmpty ? null : _phoneC.text.trim(),
        'address':
            _addressC.text.trim().isEmpty ? null : _addressC.text.trim(),
        'website':
            _websiteC.text.trim().isEmpty ? null : _websiteC.text.trim(),
      });
      if (!mounted) return;
      setState(() {
        _saving = false;
        _notice =
            'Identité enregistrée — la landing page de votre sous-domaine est à jour.';
      });
      _showToast(context, 'Identité enregistrée');
      await _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _submitError = _dioMessage(e, 'Enregistrement impossible.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic>? id = _identity;
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: <Widget>[
          _sectionTitle(
            'Identité du patronat',
            subtitle:
                'Ces informations personnalisent la page d\u2019accueil publique de votre sous-domaine (en-tête et pied de page) ainsi que l\u2019en-tête de vos documents officiels.',
          ),
          const SizedBox(height: 14),
          if (_loading) ...<Widget>[
            _skeletonBox(40),
            const SizedBox(height: 10),
            _skeletonBox(40),
            const SizedBox(height: 10),
            _skeletonBox(160),
          ] else if (id == null) ...<Widget>[
            _noticeBanner(
                'Identité indisponible — vérifiez votre connexion puis réessayez.',
                error: true),
          ] else ...<Widget>[
            _textField(
              label: 'Nom du patronat *',
              controller: _nameC,
              hint: 'Ex : Patronat National des Écoles Privées',
              error: _errors['name'],
              helper:
                  'Affiché dans l\u2019en-tête / pied de page de votre landing page publique.',
            ),
            const SizedBox(height: 14),
            _textField(
              label: 'Sigle / abréviation',
              controller: _abbrC,
              hint: 'Ex : PNEP',
            ),
            const SizedBox(height: 14),
            _textField(
              label: 'Email institutionnel',
              controller: _emailC,
              hint: 'contact@patronat.org',
              error: _errors['primaryEmail'],
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 14),
            _textField(
              label: 'Téléphone',
              controller: _phoneC,
              hint: '+229 …',
              keyboardType: TextInputType.phone,
            ),
            const SizedBox(height: 14),
            _textField(
              label: 'Adresse',
              controller: _addressC,
              hint: 'Cotonou, Bénin',
            ),
            const SizedBox(height: 14),
            _textField(
              label: 'Site web',
              controller: _websiteC,
              hint: 'https://…',
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: 16),
            _logoPanel(id),
            const SizedBox(height: 14),
            _identityChips(id),
            if (_submitError != null) ...<Widget>[
              const SizedBox(height: 14),
              _noticeBanner(_submitError!, error: true),
            ],
            if (_notice != null) ...<Widget>[
              const SizedBox(height: 14),
              _noticeBanner(_notice!, error: false),
            ],
            const SizedBox(height: 18),
            _primaryButton(
              label: _saving ? 'Enregistrement…' : 'Enregistrer',
              onPressed: widget.canWrite ? _save : null,
              busy: _saving,
              icon: Icons.save_outlined,
            ),
            if (!widget.canWrite) ...<Widget>[
              const SizedBox(height: 8),
              const Text(
                  'L\u2019enregistrement est réservé au coordonnateur et au trésorier.',
                  style: TextStyle(fontSize: 10.5, color: Color(0xFF6B7280))),
            ],
          ],
        ],
      ),
    );
  }

  /// Logo — le web utilise ImagePicker (téléversement /api/media/optimize) ;
  /// le mobile affiche le logo existant et le PRÉSERVE tel quel au PATCH
  /// (aucun endpoint média dans le repository mobile).
  Widget _logoPanel(Map<String, dynamic> id) {
    final String? logo = sOf(id['logo']);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 64,
            height: 64,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: logo != null
                ? Image.network(
                    logo,
                    fit: BoxFit.cover,
                    errorBuilder: (_, Object? __, StackTrace? ___) =>
                        const Icon(Icons.image_outlined,
                            color: Color(0xFF94A3B8)),
                  )
                : const Icon(Icons.image_outlined, color: Color(0xFF94A3B8)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Logo du patronat',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF374151))),
                const SizedBox(height: 4),
                const Text(
                    'Affiché dans l\u2019en-tête de votre landing page publique (sinon logo Academia Federis). PNG, JPG, WEBP — 8 Mo max.',
                    style: TextStyle(
                        fontSize: 10, color: Color(0xFF9CA3AF), height: 1.35)),
                if (logo == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                        'Logo non configuré — téléversez-le depuis le portail web Federis.',
                        style: TextStyle(
                            fontSize: 10,
                            fontStyle: FontStyle.italic,
                            color: Color(0xFF9CA3AF))),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Badges niveau territorial + pays — mêmes libellés web.
  Widget _identityChips(Map<String, dynamic> id) {
    final String? orgLevel = sOf(id['orgLevel']);
    final String? territoryName = sOf(id['territoryName']);
    final String? territorialLabel =
        sOf((id['territorialLevel'] as Map<String, dynamic>?)?['label']);
    final Map<String, dynamic>? country = id['country'] as Map<String, dynamic>?;
    if (orgLevel == null) return const SizedBox.shrink();
    final String levelLabel = orgLevel == 'NATIONAL'
        ? 'Patronat national'
        : (territorialLabel ?? 'Patronat territorial');
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        _badge(
          territoryName == null ? levelLabel : '$levelLabel — $territoryName',
          const Color(0xFFEFF6FF),
          const Color(0xFF1E40AF),
          fontSize: 9.5,
        ),
        if (country != null && sOf(country['name']) != null)
          _badge(
            sOf(country['name'])!,
            const Color(0xFFF1F5F9),
            const Color(0xFF334155),
            fontSize: 9.5,
          ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 2 — MATRICULE & ANONYMAT
// (matriculeSettings() + updateMatriculeSettings({format}))
// ═══════════════════════════════════════════════════════════════════════════

class _MatriculeTab extends ConsumerStatefulWidget {
  const _MatriculeTab({required this.canWrite});
  final bool canWrite;

  @override
  ConsumerState<_MatriculeTab> createState() => _MatriculeTabState();
}

class _MatriculeTabState extends ConsumerState<_MatriculeTab> {
  PatronatRepository? _repo;
  Map<String, dynamic>? _m;
  final TextEditingController _draftC = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  String? _notice;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _draftC.dispose();
    super.dispose();
  }

  bool get _canManage =>
      widget.canWrite && (_m != null && bOf(_m!['canManage']));

  String get _defaultFormat =>
      sOf(_m?['defaultFormat']) ?? '{EXAM}-{ANNEE}-{SEQ:5}';

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    try {
      final Map<String, dynamic>? m = await _repo!.matriculeSettings();
      if (!mounted) return;
      setState(() {
        _m = m;
        _draftC.text = m == null ? '' : (m['format'] ?? '').toString();
        _loading = false;
        if (m == null) {
          _error = 'Impossible de charger le format de matricule.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _m = null;
        _loading = false;
        _error =
            _dioMessage(e, 'Impossible de charger le format de matricule.');
      });
    }
  }

  /// PUT — même payload que handleSaveMatricule web ({format: … || null}).
  /// Le web lit res.data.isDefault pour le message ; le mobile recharge la
  /// configuration et dérive le même message de isDefault.
  Future<void> _save() async {
    final Map<String, dynamic>? m = _m;
    if (m == null || _saving || !_canManage) {
      return;
    }
    if (!_matriculeValid(_draftC.text)) {
      setState(() => _error = _kSeqError);
      return;
    }
    setState(() {
      _saving = true;
      _notice = null;
      _error = null;
    });
    try {
      final String trimmed = _draftC.text.trim();
      await _repo!.updateMatriculeSettings(<String, dynamic>{
        'format': trimmed.isEmpty ? null : trimmed,
      });
      final Map<String, dynamic>? fresh = await _repo!.matriculeSettings();
      if (!mounted) return;
      final bool isDefault = fresh == null ? false : bOf(fresh['isDefault']);
      setState(() {
        _m = fresh;
        _draftC.text = fresh == null ? '' : (fresh['format'] ?? '').toString();
        _saving = false;
        _notice = isDefault
            ? 'Format réinitialisé au défaut — les prochains matricules suivront ce modèle.'
            : 'Format enregistré — les prochains matricules générés suivront ce modèle.';
      });
      _showToast(context, 'Format de matricule enregistré');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _dioMessage(e, 'Enregistrement impossible.');
      });
    }
  }

  /// « Revenir au format par défaut » — même comportement local que le web
  /// (vide le brouillon ; l'enregistrement à vide applique le défaut).
  void _resetDraft() {
    setState(() {
      _draftC.clear();
      _notice = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic>? m = _m;
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: <Widget>[
          _sectionTitle(
            'Matricule & anonymat des candidats',
            subtitle:
                'Définissez librement le modèle de génération des matricules candidats. Sans personnalisation, le format établi par défaut s\u2019applique. Les anonymats (codes de saisie des notes) sont générés dans le module Candidats.',
          ),
          const SizedBox(height: 14),
          if (_loading) ...<Widget>[
            _skeletonBox(40),
            const SizedBox(height: 10),
            _skeletonBox(96),
          ] else if (m == null) ...<Widget>[
            _noticeBanner(
                _error ?? 'Format de matricule indisponible.', error: true),
          ] else ...<Widget>[
            // ── Format actuel / format défaut (deux cartes web) ───────────
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFDBEAFE)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('FORMAT APPLIQUÉ ACTUELLEMENT',
                      style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: Color(0xFF1D4ED8))),
                  const SizedBox(height: 6),
                  Text(
                    sOf(m['format']) ?? _defaultFormat,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        fontFamily: 'monospace',
                        color: kFederisNavy900),
                  ),
                  const SizedBox(height: 6),
                  _badge(
                    bOf(m['isDefault'])
                        ? 'DÉFAUT (AUCUNE PERSONNALISATION)'
                        : 'PERSONNALISÉ',
                    bOf(m['isDefault'])
                        ? const Color(0xFFF1F5F9)
                        : const Color(0xFFD1FAE5),
                    bOf(m['isDefault'])
                        ? const Color(0xFF64748B)
                        : const Color(0xFF047857),
                    fontSize: 9,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('FORMAT PAR DÉFAUT DU SYSTÈME',
                      style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: Color(0xFF64748B))),
                  const SizedBox(height: 6),
                  Text(_defaultFormat,
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          fontFamily: 'monospace',
                          color: Color(0xFF334155))),
                  const SizedBox(height: 4),
                  const Text('Exemple : BAC26-2026-00042',
                      style: TextStyle(
                          fontSize: 10, color: Color(0xFF64748B))),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ── Éditeur de modèle ─────────────────────────────────────────
            _textField(
              label: 'Votre modèle de matricule (vide = format par défaut)',
              controller: _draftC,
              hint: _defaultFormat,
              error: _matriculeValid(_draftC.text) ? null : _kSeqError,
              enabled: _canManage,
              mono: true,
              maxLength: 60,
              onChanged: (String v) => setState(() {}),
            ),
            const SizedBox(height: 10),

            // ── Aperçu en direct ──────────────────────────────────────────
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: kFederisNavy900.withValues(alpha: 0.15)),
              ),
              child: Row(
                children: <Widget>[
                  const Flexible(
                    child: Text('APERÇU (CANDIDAT N° 42)',
                        style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: Color(0xFF94A3B8))),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _matriculePreview(_draftC.text, _defaultFormat),
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          fontFamily: 'monospace',
                          color: kFederisNavy900),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // ── Jetons disponibles (cliquables, comme le web) ─────────────
            if (listOf(m['tokens']).isNotEmpty) ...<Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final Map<String, dynamic> t in listOf(m['tokens']))
                    _tokenChip(t),
                ],
              ),
              const SizedBox(height: 14),
            ],

            if (_error != null) ...<Widget>[
              _noticeBanner(_error!, error: true),
              const SizedBox(height: 10),
            ],
            if (_notice != null) ...<Widget>[
              _noticeBanner(_notice!, error: false),
              const SizedBox(height: 10),
            ],

            // ── Boutons d'action ──────────────────────────────────────────
            _primaryButton(
              label: _saving ? 'Enregistrement…' : 'Enregistrer le format',
              onPressed:
                  (_canManage && _matriculeValid(_draftC.text))
                      ? _save
                      : null,
              busy: _saving,
              icon: Icons.save_outlined,
            ),
            if (sOf(m['format']) != null ||
                _draftC.text.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 42,
                child: OutlinedButton(
                  onPressed:
                      _saving || !_canManage ? null : _resetDraft,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF374151),
                    side: const BorderSide(color: Color(0xFFD1D5DB)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('Revenir au format par défaut',
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w800)),
                ),
              ),
            ],
            if (!_canManage) ...<Widget>[
              const SizedBox(height: 8),
              const Text(
                  'La modification du format est réservée au coordonnateur, à l\u2019organisateur et au secrétaire.',
                  style: TextStyle(fontSize: 10.5, color: Color(0xFF6B7280))),
            ],
            const SizedBox(height: 14),

            // ── Note anonymats (bandeau ambre web) ────────────────────────
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Icon(Icons.calendar_month,
                      size: 18, color: Color(0xFFD97706)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: const TextStyle(
                            fontSize: 10.5,
                            color: Color(0xFF92400E),
                            height: 1.4),
                        children: <TextSpan>[
                          const TextSpan(
                              text: 'Anonymats : ',
                              style: TextStyle(fontWeight: FontWeight.w800)),
                          const TextSpan(
                              text:
                                  'générés par examen dans le module Candidats (bouton « Générer les anonymats ») — ils masquent l\u2019identité des candidats pour la saisie des notes.'),
                        ],
                      ),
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

  /// Jeton cliquable — code badge + description (même rendu que les boutons
  /// de jetons web ; l'ajout est bloqué sans permission de gestion).
  Widget _tokenChip(Map<String, dynamic> t) {
    final String token = (t['token'] ?? '').toString();
    final String description = (t['description'] ?? '').toString();
    return InkWell(
      onTap: !_canManage
          ? null
          : () => setState(() => _draftC.text = '${_draftC.text}$token'),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        constraints: const BoxConstraints(maxWidth: 320),
        decoration: BoxDecoration(
          color: _canManage ? Colors.white : const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(token,
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      fontFamily: 'monospace',
                      color: kFederisNavy900)),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(description,
                  style: const TextStyle(
                      fontSize: 10.5, color: Color(0xFF4B5563))),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 3 — RÈGLES DE CALCUL DES RÉSULTATS
// (gradingRules() + updateGradingRule() + deleteGradingRule() confirmé)
// ═══════════════════════════════════════════════════════════════════════════

class _GradingTab extends ConsumerStatefulWidget {
  const _GradingTab({required this.canWrite});
  final bool canWrite;

  @override
  ConsumerState<_GradingTab> createState() => _GradingTabState();
}

class _GradingTabState extends ConsumerState<_GradingTab> {
  PatronatRepository? _repo;
  final Map<String, TextEditingController> _passC =
      <String, TextEditingController>{};
  List<GradingRule> _rules = const <GradingRule>[];
  bool _loading = true;
  String? _savingType;
  String? _notice;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final TextEditingController c in _passC.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    try {
      final List<GradingRule> rules = await _repo!.gradingRules();
      if (!mounted) return;
      setState(() {
        _rules = rules;
        for (final GradingRule r in rules) {
          final TextEditingController c =
              _passC[r.examType] ?? TextEditingController();
          c.text = _frNum(r.passMark);
          _passC[r.examType] = c;
        }
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _rules = const <GradingRule>[];
        _loading = false;
      });
    }
  }

  /// PUT — parsing à la française (parseFrNumber web) : « 9,5 » → 9.5.
  Future<void> _saveRule(GradingRule rule) async {
    if (!widget.canWrite || _savingType != null) return;
    final String raw = (_passC[rule.examType]?.text ?? '').trim();
    final num? passMark =
        raw.isEmpty ? null : num.tryParse(raw.replaceAll(',', '.'));
    if (passMark == null) {
      setState(() =>
          _error = 'Seuils invalides — saisissez des nombres entre 0 et 20.');
      return;
    }
    setState(() {
      _savingType = rule.examType;
      _error = null;
      _notice = null;
    });
    try {
      await _repo!
          .updateGradingRule(rule.examType, <String, dynamic>{
        'passMark': passMark,
      });
      await _load(silent: true);
      if (!mounted) return;
      setState(() {
        _savingType = null;
        _notice = 'Règle ${rule.examType} enregistrée — admission '
            '${_frNum(passMark)}/20. Cette règle s\u2019applique désormais à '
            'tous les calculs (moyennes, délibération, relevés).';
      });
      _showToast(context, 'Règle ${rule.examType} enregistrée');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingType = null;
        _error = _dioMessage(e, 'Enregistrement impossible.');
      });
    }
  }

  /// DELETE — le mobile ajoute la CONFIRMATION demandée par le cahier des
  /// charges (le web réinitialise sans dialogue) puis applique les mêmes
  /// messages de succès / d'erreur.
  Future<void> _resetRule(GradingRule rule) async {
    if (!widget.canWrite || _savingType != null) return;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('Réinitialiser la règle'),
        content: Text(
            'Règle ${rule.examType} — les valeurs personnalisées seront '
            'supprimées et les valeurs par défaut s\u2019appliqueront à '
            'nouveau. Voulez-vous continuer ?'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Réinitialiser',
                style: TextStyle(color: Color(0xFFDC2626))),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _savingType = rule.examType;
      _error = null;
      _notice = null;
    });
    try {
      await _repo!.deleteGradingRule(rule.examType);
      await _load(silent: true);
      if (!mounted) return;
      setState(() {
        _savingType = null;
        _notice =
            'Règle ${rule.examType} réinitialisée — les valeurs par défaut s\u2019appliquent à nouveau.';
      });
      _showToast(context, 'Règle ${rule.examType} réinitialisée');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingType = null;
        _error = _dioMessage(e, 'Réinitialisation impossible.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: <Widget>[
          _sectionTitle('Règles de calcul des résultats'),
          const SizedBox(height: 14),
          if (_loading) ...<Widget>[
            _skeletonBox(40),
            const SizedBox(height: 10),
            _skeletonBox(160),
            const SizedBox(height: 10),
            _skeletonBox(160),
          ] else if (_rules.isEmpty) ...<Widget>[
            _noticeBanner(
                _error ?? 'Règles de calcul indisponibles.', error: true),
          ] else ...<Widget>[
            // Bandeau d'état — adaptation neutre (le compteur customCount du
            // web n'expose pas dans le modèle mobile GradingRule).
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFDBEAFE)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Icon(Icons.calendar_month,
                      size: 18, color: Color(0xFF1D4ED8)),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                        'Règles appliquées à tous les calculs (moyennes, délibération, relevés) — modifiez un type ci-dessous pour personnaliser.',
                        style: TextStyle(
                            fontSize: 10.5,
                            color: kFederisNavy900,
                            height: 1.4)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            for (final GradingRule r in _rules) ...<Widget>[
              _ruleCard(r),
              const SizedBox(height: 12),
            ],

            // Explication de la sémantique (texte web identique).
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: const Text(
                  'Le seuil de rachat doit rester inférieur à la moyenne d\u2019admission : entre les deux, ce sont les « cas limites » tranchés par le jury lors de la délibération.',
                  style: TextStyle(
                      fontSize: 10.5,
                      color: Color(0xFF4B5563),
                      height: 1.4)),
            ),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 12),
              _noticeBanner(_error!, error: true),
            ],
            if (_notice != null) ...<Widget>[
              const SizedBox(height: 12),
              _noticeBanner(_notice!, error: false),
            ],
            if (!widget.canWrite) ...<Widget>[
              const SizedBox(height: 10),
              const Text(
                  'La modification des règles de calcul est réservée au coordonnateur, à l\u2019organisateur et au secrétaire.',
                  style: TextStyle(fontSize: 10.5, color: Color(0xFF6B7280))),
            ],
          ],
        ],
      ),
    );
  }

  /// Contrôleur stable par type d'examen (jamais recréé à chaque build).
  TextEditingController _controllerFor(GradingRule r) =>
      _passC.putIfAbsent(
          r.examType, () => TextEditingController(text: _frNum(r.passMark)));

  Widget _ruleCard(GradingRule r) {
    final bool busy = _savingType == r.examType;
    return _panel(
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(_examTypeLabel(r.examType),
                      style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF111827))),
                  const SizedBox(height: 3),
                  Text(
                      'Moyenne actuelle : ${_frNum(r.passMark)}/20 — Note maximale : ${_frNum(r.maxAverage)}/20',
                      style: const TextStyle(
                          fontSize: 10.5, color: Color(0xFF6B7280))),
                ],
              ),
            ),
            _badge(
              'TYPE ${r.examType.toUpperCase()}',
              const Color(0xFFF1F5F9),
              const Color(0xFF475569),
              fontSize: 9,
            ),
          ],
        ),
        const SizedBox(height: 12),
        _textField(
          label: 'Moyenne d\u2019admission /20',
          controller: _controllerFor(r),
          enabled: widget.canWrite && _savingType == null,
          keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
        ),
        const SizedBox(height: 10),
        if (r.mentions.isNotEmpty) ...<Widget>[
          const Text('MENTIONS',
              style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.7,
                  color: Color(0xFF94A3B8))),
          const SizedBox(height: 4),
          for (final ({String label, num min, String mention}) m
              in r.mentions)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                        m.mention.isNotEmpty ? m.mention : m.label,
                        style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF111827))),
                  ),
                  Text('≥ ${_frNum(m.min)}/${_frNum(r.maxAverage)}',
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1D4ED8))),
                ],
              ),
            ),
          const SizedBox(height: 10),
        ],
        Row(
          children: <Widget>[
            Expanded(
              child: SizedBox(
                height: 40,
                child: ElevatedButton(
                  onPressed:
                      (!widget.canWrite || _savingType != null)
                          ? null
                          : () => _saveRule(r),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kFederisNavy900,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor:
                        kFederisNavy900.withValues(alpha: 0.55),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (busy)
                        const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                      else
                        const Icon(Icons.save_outlined, size: 15),
                      const SizedBox(width: 6),
                      const Text('Définir cette règle',
                          style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 40,
              child: OutlinedButton(
                onPressed:
                    (!widget.canWrite || _savingType != null)
                        ? null
                        : () => _resetRule(r),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF4B5563),
                  side: const BorderSide(color: Color(0xFFD1D5DB)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Icon(Icons.restart_alt, size: 15),
                    const SizedBox(width: 6),
                    const Text('Réinitialiser',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 4 — ABONNEMENT & PAIEMENT (subscription() en lecture)
// ═══════════════════════════════════════════════════════════════════════════

class _SubscriptionTab extends ConsumerStatefulWidget {
  const _SubscriptionTab();

  @override
  ConsumerState<_SubscriptionTab> createState() => _SubscriptionTabState();
}

class _SubscriptionTabState extends ConsumerState<_SubscriptionTab> {
  PatronatRepository? _repo;
  PatronatSubscription? _sub;
  PatronatProfile? _profile;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    try {
      final List<dynamic> out = await Future.wait(<Future<dynamic>>[
        _repo!.subscription(),
        _repo!.profile(),
      ]);
      if (!mounted) return;
      setState(() {
        _sub = out[0] as PatronatSubscription?;
        _profile = out[1] as PatronatProfile?;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return RefreshIndicator(
        onRefresh: () => _load(silent: true),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: <Widget>[
            _skeletonBox(96),
            const SizedBox(height: 10),
            _skeletonBox(40),
          ],
        ),
      );
    }
    final PatronatSubscription? sub = _sub;
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: <Widget>[
          if (sub == null) ...<Widget>[
            const Text(
                'Abonnement indisponible — reconnectez-vous et réessayez.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF6B7280))),
          ] else ...<Widget>[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text('Abonnement ${_planLabel(sub.plan)}',
                                style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF111827))),
                            const SizedBox(height: 4),
                            Text(_amountLine(sub),
                                style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF4B5563),
                                    height: 1.35)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      _badge(
                        _subscriptionLabel(sub.status),
                        _subscriptionColors(sub.status)[0],
                        _subscriptionColors(sub.status)[1],
                        fontSize: 11,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: Column(
                      children: <Widget>[
                        _kvRow('Échéance', _formatDateFr(sub.expiresAt)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: ElevatedButton(
                      onPressed: () => _showToast(context,
                          'Le règlement de l\u2019abonnement se fait depuis le portail web Federis.'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kFederisGold500,
                        foregroundColor: kFederisNavy900,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Flexible(
                            child: Text(
                                sub.status == 'ACTIVE'
                                    ? 'Renouveler / changer de plan'
                                    : 'Activer notre abonnement',
                                style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800)),
                          ),
                          const SizedBox(width: 8),
                          const Icon(Icons.open_in_new, size: 16),
                        ],
                      ),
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

  /// Montant — même mise en forme que le web
  /// (« {montant} F CFA / année scolaire — barème … » selon orgLevel).
  String _amountLine(PatronatSubscription sub) {
    final num? amount = sub.amount;
    if (amount == null) return 'Montant : —';
    final bool national = _profile?.orgLevel == 'NATIONAL';
    return '${_formatFr(amount)} F CFA / année scolaire'
        '${national ? ' — barème patronat national' : ' — barème territorial / départemental'}';
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 5 — AUDIT LOGS (auditLogs() — 30 dernières actions)
// ═══════════════════════════════════════════════════════════════════════════

class _AuditTab extends ConsumerStatefulWidget {
  const _AuditTab();

  @override
  ConsumerState<_AuditTab> createState() => _AuditTabState();
}

class _AuditTabState extends ConsumerState<_AuditTab> {
  PatronatRepository? _repo;
  List<Map<String, dynamic>> _logs = const <Map<String, dynamic>>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    try {
      final List<Map<String, dynamic>> logs = await _repo!.auditLogs();
      if (!mounted) return;
      setState(() {
        _logs = logs.length > 30 ? logs.sublist(0, 30) : logs;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _logs = const <Map<String, dynamic>>[];
        _loading = false;
      });
    }
  }

  /// Auteur de l'action si présent dans la charge brute (le web n'affiche
  /// pas d'auteur ; le mobile l'ajoute seulement lorsque l'API le fournit).
  String _authorOf(Map<String, dynamic> e) {
    final dynamic u = e['user'] ?? e['actor'] ?? e['author'];
    final String by = nameOf(u);
    if (by.isNotEmpty) return by;
    for (final String k in const <String>[
      'userEmail',
      'actorEmail',
      'authorEmail',
    ]) {
      final String? v = sOf(e[k]);
      if (v != null) return v;
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: <Widget>[
          _sectionTitle('Audit logs',
              subtitle:
                  'Journal des actions enregistrées sur votre espace patronat (30 dernières).'),
          const SizedBox(height: 14),
          if (_loading) ...<Widget>[
            _skeletonBox(64),
            const SizedBox(height: 8),
            _skeletonBox(64),
            const SizedBox(height: 8),
            _skeletonBox(64),
          ] else if (_logs.isEmpty) ...<Widget>[
            const Text('Aucune action enregistrée pour le moment.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF6B7280))),
          ] else ...<Widget>[
            for (final Map<String, dynamic> e in _logs)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(
                            child: Text(
                                (e['action'] ?? '')
                                    .toString()
                                    .replaceAll('_', ' '),
                                style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF111827))),
                          ),
                          const SizedBox(width: 8),
                          Text(_formatDateTimeFr(sOf(e['createdAt'])),
                              style: const TextStyle(
                                  fontSize: 10, color: Color(0xFF6B7280))),
                        ],
                      ),
                      if (sOf(e['resource']) != null) ...<Widget>[
                        const SizedBox(height: 4),
                        Text('Ressource : ${sOf(e['resource'])}',
                            style: const TextStyle(
                                fontSize: 11.5, color: Color(0xFF4B5563))),
                      ],
                      if (_authorOf(e).isNotEmpty) ...<Widget>[
                        const SizedBox(height: 2),
                        Text('Auteur : ${_authorOf(e)}',
                            style: const TextStyle(
                                fontSize: 11.5, color: Color(0xFF4B5563))),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
