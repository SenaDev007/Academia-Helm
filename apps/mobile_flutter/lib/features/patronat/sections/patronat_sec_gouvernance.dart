import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../patronat_permissions.dart';
import '../patronat_repository.dart';
import '../patronat_shell.dart';

// ═══════════════════════════════════════════════════════════════════════════
// GOUVERNANCE — ACADÉMIA FEDERIS mobile (application patronat)
//
// Réplique 100 % (parité web↔mobile) des pages web :
//   1. apps/web-app/src/components/federis/FederisBureauPage.tsx  (/bureau)
//      Bureau & Membres — composition officielle du bureau institutionnel :
//        GET    /federis/patronat/bureau      — composition (ordre protocolaire)
//        POST   /federis/patronat/bureau      — ajouter un membre
//        PATCH  /federis/patronat/bureau/:id  — modifier (rôle, identité)
//        DELETE /federis/patronat/bureau/:id  — retirer un membre (confirmation)
//      Lecture pour tous les membres du patronat ; création / modification /
//      suppression réservées au COORDONNATEUR (miroir de `canManage` web).
//
//   2. apps/web-app/src/components/federis/FederisTeamPage.tsx    (/team)
//      Équipe & Comptes — réservé au COORDONNATEUR (garde navigation + API) :
//        GET    /federis/patronat/users       — comptes membres
//        POST   /federis/patronat/users       — créer un compte
//        PATCH  /federis/patronat/users/:id   — fonction / état / identité
//        POST   /federis/patronat/users/:id/reset-password
//
// Libellés français strictement identiques aux chaînes des pages TSX web.
// Le catalogue des rôles du bureau est copié de BUREAU_ROLES
// (apps/api-server/src/federis/federis-bureau.service.ts) tel que renvoyé par
// GET /federis/patronat/bureau (`catalog`). Les fonctions créables de
// l'Équipe & Comptes proviennent de kCreatableFunctions / kPatronatFunctionLabels
// (patronat_permissions.dart — transposition de permissions.ts web).
// ═══════════════════════════════════════════════════════════════════════════

// ── Catalogue des rôles du bureau — miroir EXACT de BUREAU_ROLES (API) ──────
const Map<String, String> _kBureauRoles = <String, String>{
  'PRESIDENT': 'Président',
  'VICE_PRESIDENT': 'Vice-Président',
  'SECRETAIRE_GENERAL': 'Secrétaire Général',
  'SECRETAIRE_GENERAL_ADJOINT': 'Secrétaire Général Adjoint',
  'TRESORIER_GENERAL': 'Trésorier Général',
  'TRESORIER_ADJOINT': 'Trésorier Adjoint',
  'COORDONNATEUR': 'Coordonnateur',
  'CHARGE_MISSION': 'Chargé de mission',
  'MEMBRE': 'Membre',
  'CONSEILLER': 'Conseiller',
};

// ═══════════════════════════════════════════════════════════════════════════
// Utilitaires partagés (privés au fichier)
// ═══════════════════════════════════════════════════════════════════════════

/// Extrait le message d'erreur renvoyé par l'API NestJS (réponse {message}),
/// même lecture que `err?.response?.data?.message` côté web.
String _apiMessage(Object error, String fallback) {
  if (error is DioException) {
    final dynamic data = error.response?.data;
    if (data is Map) {
      final dynamic m = data['message'];
      if (m is List && m.isNotEmpty) return m.join(' ');
      if (m != null && m.toString().isNotEmpty) return m.toString();
    }
  }
  return fallback;
}

/// Date jj/mm/aaaa — même rendu que `toLocaleDateString('fr-FR')`.
String _fmtDate(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';
}

/// Initiales d'un nom complet « Nom Prénom » (comme le web : nom[0] + prénom[0]).
String _initialsOf(String fullName) {
  final List<String> parts = fullName
      .trim()
      .split(RegExp(r'\s+'))
      .where((String p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts.first[0].toUpperCase();
  return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
}

/// « Nom Prénom » (modèle mobile) → « Prénom Nom » (ordre affiché web).
String _displayName(String fullName) {
  final List<String> parts = fullName
      .trim()
      .split(RegExp(r'\s+'))
      .where((String p) => p.isNotEmpty)
      .toList();
  if (parts.length <= 1) return fullName.trim();
  return '${parts.sublist(1).join(' ')} ${parts.first}';
}

/// Libellé lisible d'un rôle du bureau.
String _bureauRoleLabel(String? role) {
  if (role == null || role.isEmpty) return 'Membre';
  return _kBureauRoles[role] ?? role;
}

/// Couleurs des badges de fonction — miroir de FUNCTION_BADGES (web).
Color _functionBg(PatronatFunction f) {
  switch (f) {
    case PatronatFunction.coordonnateur:
      return kFederisNavy900;
    case PatronatFunction.secretaire:
      return const Color(0xFFE0F2FE);
    case PatronatFunction.tresorier:
      return const Color(0xFFD1FAE5);
    case PatronatFunction.organisateur:
      return const Color(0xFFFEF3C7);
    case PatronatFunction.chargeMission:
      return const Color(0xFFEDE9FE);
    case PatronatFunction.saisieNotes:
    case PatronatFunction.operator:
    case PatronatFunction.viewer:
      return const Color(0xFFF1F5F9);
  }
}

Color _functionFg(PatronatFunction f) {
  switch (f) {
    case PatronatFunction.coordonnateur:
      return Colors.white;
    case PatronatFunction.secretaire:
      return const Color(0xFF075985);
    case PatronatFunction.tresorier:
      return const Color(0xFF065F46);
    case PatronatFunction.organisateur:
      return const Color(0xFF92400E);
    case PatronatFunction.chargeMission:
      return const Color(0xFF5B21B6);
    case PatronatFunction.saisieNotes:
    case PatronatFunction.operator:
    case PatronatFunction.viewer:
      return const Color(0xFF334155);
  }
}

/// Retour utilisateur — SnackBar (équivalent des bandeaux error/notice web).
void _snack(BuildContext context, String message, {bool error = false}) {
  final SnackBar bar = SnackBar(
    content: Text(message,
        style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 12.5)),
    backgroundColor: error ? const Color(0xFFB91C1C) : const Color(0xFF047857),
    behavior: SnackBarBehavior.floating,
    duration: const Duration(seconds: 4),
  );
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(bar);
}

// ═══════════════════════════════════════════════════════════════════════════
// Widgets visuels partagés (fed-card, fed-btn-gold, fed-badge, fed-input)
// ═══════════════════════════════════════════════════════════════════════════

/// Carte blanche institutionnelle — équivalent `.fed-card` web.
class _FederisCard extends StatelessWidget {
  const _FederisCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: const <BoxShadow>[
          BoxShadow(
              color: Color(0x0F172554),
              blurRadius: 12,
              offset: Offset(0, 3)),
        ],
      ),
      child: child,
    );
  }
}

/// Bouton doré arrondi — équivalent `.fed-btn-gold` web.
class _FederisGoldButton extends StatelessWidget {
  const _FederisGoldButton({
    required this.label,
    this.icon,
    this.onPressed,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: kFederisGold500,
        foregroundColor: kFederisNavy950,
        disabledBackgroundColor: kFederisGold500.withValues(alpha: 0.45),
        disabledForegroundColor: kFederisNavy950.withValues(alpha: 0.55),
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(999)),
        ),
        textStyle:
            const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 16),
            const SizedBox(width: 6),
          ],
          Text(label),
        ],
      ),
    );
  }
}

/// Pastille uppercase — équivalent des badges arrondis web.
class _FederisBadge extends StatelessWidget {
  const _FederisBadge({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
          color: foreground,
        ),
      ),
    );
  }
}

/// Libellé de champ uppercase — équivalent `text-[10px] font-bold uppercase`.
class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label, {this.requiredMark = false});

  final String label;
  final bool requiredMark;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        text: label.toUpperCase(),
        style: const TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
          color: Color(0xFF94A3B8),
        ),
        children: requiredMark
            ? const <TextSpan>[
                TextSpan(
                    text: ' *', style: TextStyle(color: Color(0xFFEF4444))),
              ]
            : null,
      ),
    );
  }
}

/// Champ texte — équivalent `.fed-input-light` web.
Widget _patronatField({
  required String label,
  required TextEditingController controller,
  String? hint,
  bool requiredMark = false,
  String? error,
  TextInputType? keyboard,
}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      _FieldLabel(label, requiredMark: requiredMark),
      const SizedBox(height: 6),
      TextField(
        controller: controller,
        keyboardType: keyboard,
        style: const TextStyle(
            fontSize: 13.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
        decoration: InputDecoration(
          hintText: hint,
          errorText: error,
          isDense: true,
          filled: true,
          fillColor: Colors.white,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: kFederisGold500, width: 1.4),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFF87171)),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide:
                const BorderSide(color: Color(0xFFF87171), width: 1.4),
          ),
        ),
      ),
    ],
  );
}

/// Sélecteur — équivalent du `<select class="fed-input-light">` web.
Widget _patronatDropdownField<T>({
  required String label,
  required bool requiredMark,
  required T value,
  required List<DropdownMenuItem<T>> items,
  required ValueChanged<T?> onChanged,
}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      _FieldLabel(label, requiredMark: requiredMark),
      const SizedBox(height: 6),
      DropdownButtonFormField<T>(
        value: value,
        items: items,
        onChanged: onChanged,
        isDense: true,
        icon: const Icon(Icons.expand_more, size: 18, color: Color(0xFF64748B)),
        style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: Color(0xFF0F172A)),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: Colors.white,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: kFederisGold500, width: 1.4),
          ),
        ),
      ),
    ],
  );
}

/// Options du catalogue des rôles du bureau (miroir `catalog` API).
List<DropdownMenuItem<String>> _bureauRoleItems() => _kBureauRoles.entries
    .map((MapEntry<String, String> e) => DropdownMenuItem<String>(
          value: e.key,
          child: Text(e.value,
              style: const TextStyle(
                  fontSize: 13.5, fontWeight: FontWeight.w600)),
        ))
    .toList();

/// Options des fonctions créables (kCreatableFunctions → libellés web).
List<DropdownMenuItem<PatronatFunction>> _teamFunctionItems() =>
    kCreatableFunctions
        .map((PatronatFunction f) => DropdownMenuItem<PatronatFunction>(
              value: f,
              child: Text(kPatronatFunctionLabels[f] ?? '',
                  style: const TextStyle(
                      fontSize: 13.5, fontWeight: FontWeight.w600)),
            ))
        .toList();

// ═══════════════════════════════════════════════════════════════════════════
// 1. BUREAU & MEMBRES — réplique de FederisBureauPage.tsx
// ═══════════════════════════════════════════════════════════════════════════

class PatronatBureauSection extends ConsumerStatefulWidget {
  const PatronatBureauSection();

  @override
  ConsumerState<PatronatBureauSection> createState() =>
      _PatronatBureauSectionState();
}

class _PatronatBureauSectionState
    extends ConsumerState<PatronatBureauSection> {
  static final RegExp _emailRx = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  PatronatRepository? _repo;
  List<BureauMember> _members = <BureauMember>[];
  bool _loading = true;
  bool _showCreate = false;
  bool _creating = false;
  bool _saving = false;
  String _createRole = 'MEMBRE';
  String _editRole = 'MEMBRE';
  BureauMember? _editTarget;
  final Map<String, String> _formErrors = <String, String>{};

  final TextEditingController _createFirstName = TextEditingController();
  final TextEditingController _createLastName = TextEditingController();
  final TextEditingController _createEmail = TextEditingController();
  final TextEditingController _createPhone = TextEditingController();
  final TextEditingController _editFirstName = TextEditingController();
  final TextEditingController _editLastName = TextEditingController();
  final TextEditingController _editEmail = TextEditingController();
  final TextEditingController _editPhone = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _createFirstName.dispose();
    _createLastName.dispose();
    _createEmail.dispose();
    _createPhone.dispose();
    _editFirstName.dispose();
    _editLastName.dispose();
    _editEmail.dispose();
    _editPhone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    final List<BureauMember> members = await _repo!.bureau();
    if (!mounted) return;
    setState(() {
      _members = members;
      _loading = false;
    });
  }

  // ── POST /federis/patronat/bureau ─────────────────────────────────────────
  Future<void> _create() async {
    final Map<String, String> errs = <String, String>{};
    if (_createFirstName.text.trim().isEmpty) {
      errs['firstName'] = 'Le prénom est requis';
    }
    if (_createLastName.text.trim().isEmpty) {
      errs['lastName'] = 'Le nom est requis';
    }
    if (_createEmail.text.trim().isNotEmpty &&
        !_emailRx.hasMatch(_createEmail.text.trim())) {
      errs['email'] = 'Adresse électronique invalide';
    }
    setState(() {
      _formErrors
        ..clear()
        ..addAll(errs);
    });
    if (errs.isNotEmpty) return;
    setState(() => _creating = true);
    try {
      await _repo!.addBureauMember(<String, dynamic>{
        'firstName': _createFirstName.text.trim(),
        'lastName': _createLastName.text.trim(),
        'role': _createRole,
        if (_createEmail.text.trim().isNotEmpty)
          'email': _createEmail.text.trim().toLowerCase(),
        if (_createPhone.text.trim().isNotEmpty)
          'phone': _createPhone.text.trim(),
      });
      if (!mounted) return;
      final String first = _createFirstName.text.trim();
      final String last = _createLastName.text.trim();
      _createFirstName.clear();
      _createLastName.clear();
      _createEmail.clear();
      _createPhone.clear();
      setState(() {
        _showCreate = false;
        _createRole = 'MEMBRE';
      });
      _snack(context, '$first $last a rejoint le bureau.');
      await _load();
    } catch (Object e) {
      if (!mounted) return;
      _snack(context, _apiMessage(e, 'Création impossible.'), error: true);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _startEdit(BureauMember m) {
    final List<String> parts = m.fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((String p) => p.isNotEmpty)
        .toList();
    setState(() {
      _editTarget = m;
      _editFirstName.text = parts.length > 1 ? parts.sublist(1).join(' ') : '';
      _editLastName.text = parts.isNotEmpty ? parts.first : '';
      _editEmail.text = m.email ?? '';
      _editPhone.text = m.phone ?? '';
      _editRole =
          _kBureauRoles.containsKey(m.role) ? (m.role ?? 'MEMBRE') : 'MEMBRE';
      _formErrors.clear();
    });
  }

  // ── PATCH /federis/patronat/bureau/:id ────────────────────────────────────
  Future<void> _update() async {
    final BureauMember? target = _editTarget;
    if (target == null) return;
    setState(() => _saving = true);
    try {
      await _repo!.updateBureauMember(target.id, <String, dynamic>{
        'firstName': _editFirstName.text.trim(),
        'lastName': _editLastName.text.trim(),
        'role': _editRole,
        if (_editEmail.text.trim().isNotEmpty)
          'email': _editEmail.text.trim().toLowerCase()
        else
          'email': null,
        if (_editPhone.text.trim().isNotEmpty)
          'phone': _editPhone.text.trim()
        else
          'phone': null,
      });
      if (!mounted) return;
      setState(() => _editTarget = null);
      _snack(context, 'Membre mis à jour.');
      await _load();
    } catch (Object e) {
      if (!mounted) return;
      _snack(context, _apiMessage(e, 'Modification impossible.'), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── DELETE /federis/patronat/bureau/:id (confirmation) ────────────────────
  Future<void> _delete(BureauMember m) async {
    final String roleLabel = _bureauRoleLabel(m.role);
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Retirer du bureau',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: Text(
          'Retirer ${_displayName(m.fullName)} ($roleLabel) du bureau ? '
          'Cette action est définitive.',
          style: const TextStyle(fontSize: 13, height: 1.45),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Retirer',
                style: TextStyle(
                    color: Color(0xFFDC2626), fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo!.deleteBureauMember(m.id);
      if (!mounted) return;
      _snack(context, '${_displayName(m.fullName)} a été retiré(e) du bureau.');
      await _load();
    } catch (Object e) {
      if (!mounted) return;
      _snack(context, _apiMessage(e, 'Suppression impossible.'), error: true);
    }
  }

  // ── Rendu ─────────────────────────────────────────────────────────────────

  Widget _bureauAvatar(BureauMember m) {
    final Widget fallback = Container(
      width: 52,
      height: 52,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: kFederisNavy900.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        _initialsOf(m.fullName),
        style: const TextStyle(
            fontSize: 17, fontWeight: FontWeight.w800, color: kFederisNavy900),
      ),
    );
    final String photo = m.photo ?? '';
    if (photo.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 52,
        height: 52,
        child: Image.network(
          photo,
          fit: BoxFit.cover,
          errorBuilder:
              (BuildContext c, Object e, StackTrace? s) => fallback,
        ),
      ),
    );
  }

  Widget _header(bool canManage) {
    return _FederisCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const _FederisBadge(
                label: 'Module gouvernance',
                background: Color(0xFFEFF3F8),
                foreground: kFederisNavy900,
              ),
              const Spacer(),
              if (canManage)
                _FederisGoldButton(
                  label: _showCreate ? 'Annuler' : 'Nouveau Membre',
                  icon: _showCreate ? Icons.close : Icons.add,
                  onPressed: () => setState(() {
                    _showCreate = !_showCreate;
                    _editTarget = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const PatronatSectionHeader(
            title: 'Bureau & Membres',
            subtitle:
                'Composition officielle du bureau du patronat — président, '
                'secrétariat, trésorerie et conseillers. Ces informations sont '
                'persistées et suivies dans le journal d\'audit.',
          ),
          Text('${_members.length}',
              style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: kFederisNavy900)),
          const SizedBox(height: 2),
          const Text('MEMBRES',
              style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: Color(0xFF94A3B8))),
        ],
      ),
    );
  }

  Widget _createForm() {
    return _FederisCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('Nouveau membre du bureau',
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w800, color: kFederisNavy900)),
          const SizedBox(height: 14),
          _patronatField(
            label: 'Prénom',
            requiredMark: true,
            controller: _createFirstName,
            hint: 'Awa',
            keyboard: TextInputType.name,
            error: _formErrors['firstName'],
          ),
          const SizedBox(height: 12),
          _patronatField(
            label: 'Nom',
            requiredMark: true,
            controller: _createLastName,
            hint: 'Dossou',
            keyboard: TextInputType.name,
            error: _formErrors['lastName'],
          ),
          const SizedBox(height: 12),
          _patronatDropdownField<String>(
            label: 'Rôle au bureau',
            requiredMark: true,
            value: _createRole,
            items: _bureauRoleItems(),
            onChanged: (String? v) {
              if (v != null) setState(() => _createRole = v);
            },
          ),
          const SizedBox(height: 12),
          _patronatField(
            label: 'Email (optionnel)',
            controller: _createEmail,
            hint: 'awa.dossou@patronat.org',
            keyboard: TextInputType.emailAddress,
            error: _formErrors['email'],
          ),
          const SizedBox(height: 12),
          _patronatField(
            label: 'Téléphone (optionnel)',
            controller: _createPhone,
            hint: '+229 …',
            keyboard: TextInputType.phone,
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: _FederisGoldButton(
              label: _creating ? 'Ajout…' : 'Ajouter au bureau',
              onPressed: _creating ? null : _create,
            ),
          ),
        ],
      ),
    );
  }

  Widget _editForm() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFCD34D), width: 2),
        boxShadow: const <BoxShadow>[
          BoxShadow(
              color: Color(0x0F172554),
              blurRadius: 12,
              offset: Offset(0, 3)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('Modifier — ${_displayName(_editTarget!.fullName)}',
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: kFederisNavy900)),
          const SizedBox(height: 14),
          _patronatField(
              label: 'Prénom',
              controller: _editFirstName,
              keyboard: TextInputType.name),
          const SizedBox(height: 12),
          _patronatField(
              label: 'Nom',
              controller: _editLastName,
              keyboard: TextInputType.name),
          const SizedBox(height: 12),
          _patronatDropdownField<String>(
            label: 'Rôle',
            requiredMark: false,
            value: _editRole,
            items: _bureauRoleItems(),
            onChanged: (String? v) {
              if (v != null) setState(() => _editRole = v);
            },
          ),
          const SizedBox(height: 12),
          _patronatField(
              label: 'Email',
              controller: _editEmail,
              keyboard: TextInputType.emailAddress),
          const SizedBox(height: 12),
          _patronatField(
              label: 'Téléphone',
              controller: _editPhone,
              keyboard: TextInputType.phone),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              TextButton(
                onPressed: () => setState(() => _editTarget = null),
                child: const Text('Annuler',
                    style: TextStyle(
                        color: Color(0xFF64748B),
                        fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 8),
              _FederisGoldButton(
                label: _saving ? 'Enregistrement…' : 'Enregistrer',
                onPressed: _saving ? null : _update,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _emptyCard(bool canManage) {
    return _FederisCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      child: Column(
        children: <Widget>[
          const Icon(Icons.account_balance_outlined,
              size: 40, color: Color(0xFFD1D5DB)),
          const SizedBox(height: 10),
          Text(
            canManage
                ? 'Aucun membre enregistré au bureau. Ajoutez le président, le '
                    'secrétaire général et les autres membres pour composer '
                    'votre bureau officiel.'
                : 'Le coordonnateur du patronat n\'a pas encore composé le bureau.',
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 12.5, color: Color(0xFF64748B), height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _memberCard(BureauMember m, bool canManage) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: _FederisCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _bureauAvatar(m),
            const SizedBox(height: 12),
            Text(_displayName(m.fullName),
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: kFederisNavy900)),
            const SizedBox(height: 3),
            Text(_bureauRoleLabel(m.role).toUpperCase(),
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: kFederisNavy900)),
            if ((m.email ?? '').isNotEmpty || (m.phone ?? '').isNotEmpty)
              ...<Widget>[
                const SizedBox(height: 6),
                if ((m.email ?? '').isNotEmpty)
                  Text(m.email!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF64748B))),
                if ((m.phone ?? '').isNotEmpty)
                  Text(m.phone!,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF64748B))),
              ],
            if (canManage) ...<Widget>[
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.only(top: 8),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xFFEFF3F8))),
                ),
                child: Row(
                  children: <Widget>[
                    const Spacer(),
                    IconButton(
                      tooltip: 'Modifier ce membre',
                      icon: const Icon(Icons.edit_outlined,
                          size: 19, color: Color(0xFF94A3B8)),
                      onPressed: () => _startEdit(m),
                    ),
                    const SizedBox(width: 2),
                    IconButton(
                      tooltip: 'Retirer du bureau',
                      icon: const Icon(Icons.delete_outline,
                          size: 19, color: Color(0xFF94A3B8)),
                      onPressed: () => _delete(m),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool canManage = normalizePatronatRole(
            ref.watch(authControllerProvider).user?.role) ==
        PatronatFunction.coordonnateur;
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 2.6),
        ),
      );
    }
    return RefreshIndicator(
      color: kFederisGold500,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: <Widget>[
          _header(canManage),
          if (canManage && _showCreate) ...<Widget>[
            const SizedBox(height: 16),
            _createForm(),
          ],
          if (_editTarget != null) ...<Widget>[
            const SizedBox(height: 16),
            _editForm(),
          ],
          const SizedBox(height: 16),
          if (_members.isEmpty)
            _emptyCard(canManage)
          else
            ..._members.map((BureauMember m) => _memberCard(m, canManage)),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 2. ÉQUIPE & COMPTES — réplique de FederisTeamPage.tsx (coordonnateur)
// ═══════════════════════════════════════════════════════════════════════════

class PatronatTeamSection extends ConsumerStatefulWidget {
  const PatronatTeamSection();

  @override
  ConsumerState<PatronatTeamSection> createState() =>
      _PatronatTeamSectionState();
}

class _PatronatTeamSectionState extends ConsumerState<PatronatTeamSection> {
  static final RegExp _emailRx = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  PatronatRepository? _repo;
  List<TeamMember> _members = <TeamMember>[];
  bool _loading = true;
  bool _showCreate = false;
  bool _creating = false;
  bool _savingIdentity = false;
  bool _resetting = false;
  PatronatFunction _function = PatronatFunction.secretaire;
  TeamMember? _identityTarget;
  final Map<String, String> _formErrors = <String, String>{};

  final TextEditingController _firstName = TextEditingController();
  final TextEditingController _lastName = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _idFirstName = TextEditingController();
  final TextEditingController _idLastName = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    _phone.dispose();
    _password.dispose();
    _idFirstName.dispose();
    _idLastName.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    final List<TeamMember> members = await _repo!.users();
    if (!mounted) return;
    setState(() {
      _members = members;
      _loading = false;
    });
  }

  // ── POST /federis/patronat/users ──────────────────────────────────────────
  Future<void> _create() async {
    final Map<String, String> errs = <String, String>{};
    if (_firstName.text.trim().isEmpty) {
      errs['firstName'] = 'Le prénom est requis';
    }
    if (_lastName.text.trim().isEmpty) {
      errs['lastName'] = 'Le nom est requis';
    }
    if (_email.text.trim().isEmpty) {
      errs['email'] = 'L\'adresse électronique est requise';
    } else if (!_emailRx.hasMatch(_email.text.trim())) {
      errs['email'] = 'Adresse électronique invalide';
    }
    if (_password.text.length < 8) {
      errs['password'] = 'Le mot de passe doit contenir au moins 8 caractères.';
    }
    setState(() {
      _formErrors
        ..clear()
        ..addAll(errs);
    });
    if (errs.isNotEmpty) return;
    setState(() => _creating = true);
    try {
      await _repo!.createUser(<String, dynamic>{
        'firstName': _firstName.text.trim(),
        'lastName': _lastName.text.trim(),
        'email': _email.text.trim(),
        if (_phone.text.trim().isNotEmpty) 'phone': _phone.text.trim(),
        'function': patronatFunctionApiValue(_function),
        'password': _password.text,
      });
      if (!mounted) return;
      _firstName.clear();
      _lastName.clear();
      _email.clear();
      _phone.clear();
      _password.clear();
      setState(() {
        _showCreate = false;
        _function = PatronatFunction.secretaire;
      });
      _snack(context, 'Compte créé.');
      await _load();
    } catch (Object e) {
      if (!mounted) return;
      _snack(context, _apiMessage(e, 'Création impossible.'), error: true);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  // ── PATCH /federis/patronat/users/:id — changer la fonction ───────────────
  Future<void> _changeFunction(TeamMember m, PatronatFunction fn) async {
    try {
      await _repo!.updateUser(m.id, <String, dynamic>{
        'function': patronatFunctionApiValue(fn),
      });
      if (!mounted) return;
      _snack(context,
          '${_displayName(m.fullName)} est désormais ${kPatronatFunctionLabels[fn] ?? m.role}.');
      await _load();
    } catch (Object e) {
      if (!mounted) return;
      _snack(context, _apiMessage(e, 'Modification impossible.'), error: true);
    }
  }

  // ── PATCH /federis/patronat/users/:id — activer / désactiver ──────────────
  Future<void> _toggleActive(TeamMember m) async {
    try {
      await _repo!.updateUser(m.id, <String, dynamic>{
        'isActive': !m.isActive,
      });
      if (!mounted) return;
      _snack(
        context,
        m.isActive
            ? 'Compte de ${_displayName(m.fullName)} désactivé.'
            : 'Compte de ${_displayName(m.fullName)} réactivé.',
      );
      await _load();
    } catch (Object e) {
      if (!mounted) return;
      _snack(context, _apiMessage(e, 'Modification impossible.'), error: true);
    }
  }

  // ── PATCH /federis/patronat/users/:id — corriger l'identité ───────────────
  void _startIdentityEdit(TeamMember m) {
    final List<String> parts = m.fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((String p) => p.isNotEmpty)
        .toList();
    setState(() {
      _identityTarget = m;
      _idFirstName.text = parts.length > 1 ? parts.sublist(1).join(' ') : '';
      _idLastName.text = parts.isNotEmpty ? parts.first : '';
    });
  }

  Future<void> _submitIdentity() async {
    final TeamMember? target = _identityTarget;
    if (target == null) return;
    setState(() => _savingIdentity = true);
    try {
      await _repo!.updateUser(target.id, <String, dynamic>{
        'firstName': _idFirstName.text.trim(),
        'lastName': _idLastName.text.trim(),
      });
      if (!mounted) return;
      setState(() => _identityTarget = null);
      _snack(context, 'Membre mis à jour.');
      await _load();
    } catch (Object e) {
      if (!mounted) return;
      _snack(context, _apiMessage(e, 'Modification impossible.'), error: true);
    } finally {
      if (mounted) setState(() => _savingIdentity = false);
    }
  }

  // ── POST /federis/patronat/users/:id/reset-password ───────────────────────
  // DTO API : {password} (8-72 caractères) — le coordonnateur saisit le
  // nouveau mot de passe qu'il communique au membre (même règle que le web).
  Future<void> _resetPassword(TeamMember m) async {
    final TextEditingController pwdCtrl = TextEditingController();
    String? pwdError;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setDlg) =>
            AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Réinitialiser le mot de passe',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Nouveau mot de passe pour ${_displayName(m.fullName)} '
                '(${m.email}). Il devra être communiqué au membre.',
                style: const TextStyle(fontSize: 13, height: 1.45),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pwdCtrl,
                obscureText: true,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Nouveau mot de passe',
                  hintText: '8 caractères minimum',
                  errorText: pwdError,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: () {
                final String pwd = pwdCtrl.text.trim();
                if (pwd.length < 8 || pwd.length > 72) {
                  setDlg(() =>
                      pwdError = 'Le mot de passe doit contenir entre 8 et 72 caractères.');
                  return;
                }
                Navigator.of(ctx).pop(true);
              },
              child: const Text('Réinitialiser',
                  style: TextStyle(
                      color: kFederisGold600, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _resetting = true);
    try {
      await _repo!.resetUserPassword(m.id, pwdCtrl.text.trim());
      if (!mounted) return;
      _snack(context, 'Mot de passe réinitialisé.');
      await _load();
    } catch (Object e) {
      if (!mounted) return;
      _snack(context, _apiMessage(e, 'Réinitialisation impossible.'),
          error: true);
    } finally {
      pwdCtrl.dispose();
      if (mounted) setState(() => _resetting = false);
    }
  }

  // ── Rendu ─────────────────────────────────────────────────────────────────

  Widget _header() {
    return _FederisCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const _FederisBadge(
                label: 'Module équipe',
                background: Color(0xFFEFF3F8),
                foreground: kFederisNavy900,
              ),
              const Spacer(),
              _FederisGoldButton(
                label: _showCreate ? 'Fermer' : 'Créer un compte',
                onPressed: () => setState(() => _showCreate = !_showCreate),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const PatronatSectionHeader(
            title: 'Équipe & Comptes',
            subtitle:
                'Créez les comptes de votre équipe patronale. Chaque membre se '
                'connecte avec son email et accède uniquement aux fonctions de '
                'son rôle : secrétaire, trésorier, organisateur, chargé de mission.',
          ),
          Text('${_members.length}',
              style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: kFederisNavy900)),
          const SizedBox(height: 2),
          const Text('COMPTES MEMBRES',
              style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: Color(0xFF94A3B8))),
        ],
      ),
    );
  }

  Widget _createForm() {
    return _FederisCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('Nouveau compte membre',
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w800, color: kFederisNavy900)),
          const SizedBox(height: 14),
          _patronatField(
            label: 'Prénom',
            requiredMark: true,
            controller: _firstName,
            hint: 'Awa',
            keyboard: TextInputType.name,
            error: _formErrors['firstName'],
          ),
          const SizedBox(height: 12),
          _patronatField(
            label: 'Nom',
            requiredMark: true,
            controller: _lastName,
            hint: 'Dossou',
            keyboard: TextInputType.name,
            error: _formErrors['lastName'],
          ),
          const SizedBox(height: 12),
          _patronatField(
            label: 'Email (identifiant de connexion)',
            requiredMark: true,
            controller: _email,
            hint: 'awa.dossou@patronat.org',
            keyboard: TextInputType.emailAddress,
            error: _formErrors['email'],
          ),
          const SizedBox(height: 12),
          _patronatField(
            label: 'Téléphone (optionnel)',
            controller: _phone,
            hint: '+229 97 00 00 00',
            keyboard: TextInputType.phone,
          ),
          const SizedBox(height: 12),
          _patronatDropdownField<PatronatFunction>(
            label: 'Fonction',
            requiredMark: true,
            value: _function,
            items: _teamFunctionItems(),
            onChanged: (PatronatFunction? v) {
              if (v != null) setState(() => _function = v);
            },
          ),
          const SizedBox(height: 12),
          _patronatField(
            label: 'Mot de passe (min. 8 caractères)',
            requiredMark: true,
            controller: _password,
            hint: 'À communiquer au membre',
            error: _formErrors['password'],
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: _FederisGoldButton(
              label: _creating ? 'Création…' : 'Créer le compte',
              onPressed: _creating ? null : _create,
            ),
          ),
        ],
      ),
    );
  }

  Widget _identityForm() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFCD34D), width: 2),
        boxShadow: const <BoxShadow>[
          BoxShadow(
              color: Color(0x0F172554),
              blurRadius: 12,
              offset: Offset(0, 3)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('Corriger l\'identité — ${_displayName(_identityTarget!.fullName)}',
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: kFederisNavy900)),
          const SizedBox(height: 14),
          _patronatField(
              label: 'Prénom',
              controller: _idFirstName,
              keyboard: TextInputType.name),
          const SizedBox(height: 12),
          _patronatField(
              label: 'Nom',
              controller: _idLastName,
              keyboard: TextInputType.name),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              TextButton(
                onPressed: () => setState(() => _identityTarget = null),
                child: const Text('Annuler',
                    style: TextStyle(
                        color: Color(0xFF64748B),
                        fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 8),
              _FederisGoldButton(
                label: _savingIdentity ? 'Enregistrement…' : 'Enregistrer',
                onPressed: _savingIdentity ? null : _submitIdentity,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _rowIconButton(IconData icon, String tooltip, VoidCallback? onPressed) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 18, color: const Color(0xFF64748B)),
      padding: const EdgeInsets.all(8),
      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
    );
  }

  Widget _memberRow(TeamMember m, String selfEmail) {
    final bool isSelf =
        selfEmail.isNotEmpty && m.email.toLowerCase() == selfEmail;
    final PatronatFunction fn = normalizePatronatRole(m.role);
    final String fnLabel = kPatronatFunctionLabels[fn] ?? m.role;
    final bool fnCreatable = kCreatableFunctions.contains(fn);
    final String createdAt = _fmtDate(m.createdAt);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 46,
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: m.isActive
                      ? kFederisNavy900.withValues(alpha: 0.08)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _initialsOf(m.fullName),
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: m.isActive
                          ? kFederisNavy900
                          : const Color(0xFF94A3B8)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(_displayName(m.fullName),
                            style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: kFederisNavy900)),
                        if (isSelf)
                          const _FederisBadge(
                            label: 'Vous',
                            background: kFederisNavy900,
                            foreground: Colors.white,
                          ),
                        _FederisBadge(
                          label: fnLabel,
                          background: _functionBg(fn),
                          foreground: _functionFg(fn),
                        ),
                        if (!m.isActive)
                          const _FederisBadge(
                            label: 'Désactivé',
                            background: Color(0xFFFEE2E2),
                            foreground: Color(0xFFB91C1C),
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      createdAt.isEmpty
                          ? m.email
                          : '${m.email} • Créé le $createdAt',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                          color: Color(0xFF94A3B8)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              // ── Select fonction (désactivé pour son propre compte) ──
              Opacity(
                opacity: isSelf ? 0.45 : 1,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<PatronatFunction>(
                      value: fnCreatable ? fn : null,
                      hint: Text(fnLabel,
                          style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A))),
                      icon: const Icon(Icons.expand_more,
                          size: 16, color: Color(0xFF64748B)),
                      isDense: true,
                      items: _teamFunctionItems(),
                      onChanged: isSelf
                          ? null
                          : (PatronatFunction? v) {
                              if (v != null) _changeFunction(m, v);
                            },
                    ),
                  ),
                ),
              ),
              // ── Corriger l'identité ──
              _rowIconButton(Icons.edit_outlined, 'Corriger l\'identité',
                  () => _startIdentityEdit(m)),
              // ── Réinitialiser le mot de passe ──
              _rowIconButton(
                  Icons.lock_outline,
                  'Réinitialiser le mot de passe',
                  _resetting ? null : () => _resetPassword(m)),
              // ── Activer / désactiver ──
              TextButton(
                onPressed: isSelf ? null : () => _toggleActive(m),
                style: TextButton.styleFrom(
                  backgroundColor: m.isActive
                      ? const Color(0xFFFEF2F2)
                      : const Color(0xFFECFDF5),
                  foregroundColor: m.isActive
                      ? const Color(0xFFB91C1C)
                      : const Color(0xFF047857),
                  disabledForegroundColor: m.isActive
                      ? const Color(0xFFB91C1C).withValues(alpha: 0.45)
                      : const Color(0xFF047857).withValues(alpha: 0.45),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                  textStyle: const TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.w800),
                ),
                child: Text(m.isActive ? 'Désactiver' : 'Réactiver'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _membersCard(String selfEmail) {
    final int actives = _members.where((TeamMember m) => m.isActive).length;
    return _FederisCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Row(
              children: <Widget>[
                const Expanded(
                  child: Text('Membres du patronat',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: kFederisNavy900)),
                ),
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                      color: Color(0xFF22C55E), shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Text('$actives actifs',
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF16A34A))),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFEFF3F8)),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 44),
              child: Center(
                child: Text(
                  'Chargement de l\'équipe…',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF94A3B8)),
                ),
              ),
            )
          else if (_members.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 44),
              child: Center(
                child: Text(
                  'Aucun membre — créez le premier compte de votre équipe.',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF94A3B8)),
                ),
              ),
            )
          else
            ..._members.map((TeamMember m) => _memberRow(m, selfEmail)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AuthState auth = ref.watch(authControllerProvider);
    final String selfEmail = (auth.user?.email ?? '').toLowerCase();
    return RefreshIndicator(
      color: kFederisGold500,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: <Widget>[
          _header(),
          if (_showCreate) ...<Widget>[
            const SizedBox(height: 16),
            _createForm(),
          ],
          if (_identityTarget != null) ...<Widget>[
            const SizedBox(height: 16),
            _identityForm(),
          ],
          const SizedBox(height: 16),
          _membersCard(selfEmail),
        ],
      ),
    );
  }
}
