import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/academic_year_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../pedagogy/pedagogy_shared.dart' show PedaButton;
import '../../../shared/widgets/helm_widgets.dart';
import 'settings_repository.dart';
import 'settings_shared.dart';
import 'settings_tabs_access.dart';
import 'settings_tabs_business.dart';

// ═══════════════════════════════════════════════════════════════════════════
// MODULE PARAMÈTRES — réplique de la page web /app/settings (module
// transversal). 13 onglets avec les labels EXACTS du web :
//   1. Identité                (identité versionnée + géoloc + signature)
//   2. Écoles & Groupe         (promoteur — écoles annexes)
//   3. Année scolaire          (CRUD + activation + clôture + duplication)
//   4. Bilingue                (activation + migration + impact)
//   5. Structure               (structure pédagogique + niveaux)
//   6. Ma signature de directeur (dessin → apposée sur les bulletins)
//   7. Modules                 (feature flags on/off)
//   8. Rôles                   (RBAC : rôles + utilisateurs)
//   9. E-mail                  (Gmail de l'école — test + journal)
//  10. WhatsApp                (overview + préférences)
//  11. Facturation             (plan Helm + factures)
//  12. Sécurité                (politique mots de passe, 2FA, sessions)
//  13. Appareils autorisés     (connectés + historique de connexions)
// Chaque onglet charge ses propres données (mêmes endpoints que le web).
// ═══════════════════════════════════════════════════════════════════════════

const List<({String id, String label, IconData icon})> kSettingsTabs =
    <({String id, String label, IconData icon})>[
  (id: 'identity', label: 'Identité', icon: Icons.public_outlined),
  (id: 'group', label: 'Écoles & Groupe', icon: Icons.domain_outlined),
  (id: 'academic-year', label: 'Année scolaire', icon: Icons.calendar_month_outlined),
  (id: 'bilingual', label: 'Bilingue', icon: Icons.translate_outlined),
  (id: 'structure', label: 'Structure', icon: Icons.account_tree_outlined),
  (id: 'director-signature', label: 'Ma signature de directeur', icon: Icons.draw_outlined),
  (id: 'features', label: 'Modules', icon: Icons.toggle_on_outlined),
  (id: 'roles', label: 'Rôles', icon: Icons.manage_accounts_outlined),
  (id: 'email', label: 'E-mail', icon: Icons.mail_outline),
  (id: 'whatsapp', label: 'WhatsApp', icon: Icons.chat_outlined),
  (id: 'billing', label: 'Facturation', icon: Icons.credit_card_outlined),
  (id: 'security', label: 'Sécurité', icon: Icons.shield_outlined),
  (id: 'appareils', label: 'Appareils autorisés', icon: Icons.smartphone_outlined),
];

class SettingsModuleScreen extends ConsumerStatefulWidget {
  const SettingsModuleScreen({super.key});

  @override
  ConsumerState<SettingsModuleScreen> createState() =>
      _SettingsModuleScreenState();
}

class _SettingsModuleScreenState extends ConsumerState<SettingsModuleScreen> {
  String _activeTab = 'identity';
  // ⭐ Onglet « Ma signature de directeur » visible UNIQUEMENT si le compte
  //    a été assigné directeur via le module RH → onglet Administration.
  //    null = indéterminé (erreur réseau — onglet AFFICHÉ avec bannière,
  //    comme la carte rouge « Réessayer » du web — plus de masquage silencieux).
  bool? _directorSignatureAllowed;

  @override
  void initState() {
    super.initState();
    _resolveDirectorSignatureScope();
  }

  Future<void> _resolveDirectorSignatureScope() async {
    try {
      final SettingsRepository repo = SettingsRepository(
          ref.read(apiClientProvider).dio);
      // ⭐ 2026-12-09 — endpoint WEB /hr/director-signature (payload
      //    { levels[] … }) — même résolution que le web, y compris les rôles
      //    DIRECTEUR_DES_ETUDES / SUPER_DIRECTOR et le rapprochement staff par
      //    userId OU email (bug « zone de signature absente »).
      final Map<String, dynamic>? scope = await repo.directorSignature();
      if (!mounted) return;
      final List<dynamic> levels =
          (scope?['levels'] as List<dynamic>?) ?? const <dynamic>[];
      // ⭐ 2026-12-09 (double casquette promoteur) — onglet affiché dès que le
      //    backend résout un poste de direction : levels[] non vide OU filets
      //    hasFiches / hasDirectorProfile à true OU signature déjà enregistrée.
      final bool allowed = levels.isNotEmpty ||
          scope?['hasDirectorProfile'] == true ||
          scope?['hasFiches'] == true ||
          levels.any((dynamic l) =>
              (l as Map<String, dynamic>)['hasSignature'] == true ||
              (l['signatureDataUrl'] as String?)?.isNotEmpty == true);
      setState(() {
        _directorSignatureAllowed = allowed;
      });
    } catch (_) {
      if (mounted) setState(() => _directorSignatureAllowed = null);
    }
  }

  /// Onglets visibles — l'onglet signature entre pour un directeur affecté
  /// (RH → Administration) OU quand le périmètre est indéterminé (erreur
  /// réseau) : la section dédiée affiche alors le bandeau explicatif.
  /// ⭐ déc. 2026 (fix audit parité) — gating de RÔLE comme le web :
  ///   • « Écoles & Groupe » : PROMOTER_GROUP_SETTINGS_ROLES uniquement
  ///     (PROMOTER, PROMOTEUR, SCHOOL_OWNER, SUPER_DIRECTOR) ;
  ///   • « E-mail » / « WhatsApp » : PLATFORM_OWNER/ADMIN, PROMOTEUR/PROMOTER,
  ///     DIRECTOR/DIRECTEUR, ADMIN (+ permission PARAMETRES_email/whatsapp
  ///     côté web — la liste de rôles couvre le bypass) ;
  ///   • « Appareils autorisés » : PLATFORM_OWNER/ADMIN, PROMOTEUR/PROMOTER,
  ///     DIRECTOR, ADMIN.
  ///     Sans ce filtre, les rôles non éligibles ouvrent des onglets dont les
  ///     données répondent 403 → « onglets vides ».
  List<({String id, String label, IconData icon})> get _visibleTabs {
    final String role =
        (ref.read(authControllerProvider).user?.role ?? '').trim().toUpperCase();
    const Set<String> promoterGroup = <String>{
      'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SUPER_DIRECTOR',
    };
    const Set<String> emailWhatsapp = <String>{
      'PLATFORM_OWNER', 'PLATFORM_ADMIN', 'PROMOTEUR', 'PROMOTER',
      'DIRECTOR', 'DIRECTEUR', 'ADMIN',
    };
    const Set<String> devices = <String>{
      'PLATFORM_OWNER', 'PLATFORM_ADMIN', 'PROMOTEUR', 'PROMOTER',
      'DIRECTOR', 'ADMIN',
    };
    bool canSee(String id) {
      switch (id) {
        case 'group':
          return promoterGroup.contains(role);
        case 'email':
        case 'whatsapp':
          return emailWhatsapp.contains(role);
        case 'appareils':
          return devices.contains(role);
        default:
          return true;
      }
    }

    return kSettingsTabs
        .where((({String id, String label, IconData icon}) t) =>
            canSee(t.id) &&
            (t.id != 'director-signature' ||
                _directorSignatureAllowed != false))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête du module (comme le web) ──
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Paramètres',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              SizedBox(height: 3),
              Text(
                'Configuration transversale de l\u2019application et de l\u2019établissement',
                style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Barre d'onglets scrollable (labels exacts web) ──
        _TabBar(
          tabs: _visibleTabs,
          active: _activeTab,
          onSelect: (String id) => setState(() => _activeTab = id),
        ),
        const SizedBox(height: 12),

        // ── Contenu ──
        Expanded(child: _TabContent(active: _activeTab)),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre d'onglets — chips scrollables (même style que le module Examens).
// ─────────────────────────────────────────────────────────────────────────────
class _TabBar extends StatelessWidget {
  const _TabBar({
    required this.tabs,
    required this.active,
    required this.onSelect,
  });

  final List<({String id, String label, IconData icon})> tabs;
  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: tabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String label, IconData icon}) tab = tabs[i];
          final bool isActive = tab.id == active;
          return Material(
            color: isActive ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(19),
            child: InkWell(
              onTap: () => onSelect(tab.id),
              borderRadius: BorderRadius.circular(19),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(19),
                  border: Border.all(
                    color: isActive
                        ? HelmPalette.navySite
                        : HelmPalette.navySite.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(tab.icon,
                        size: 14,
                        color: isActive ? Colors.white : HelmPalette.graphite500),
                    const SizedBox(width: 6),
                    Text(
                      tab.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                        color: isActive ? Colors.white : HelmPalette.graphite700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TabContent extends StatelessWidget {
  const _TabContent({required this.active});

  final String active;

  @override
  Widget build(BuildContext context) {
    switch (active) {
      case 'identity':
        return const SettingsIdentityTab();
      case 'group':
        return const SettingsGroupTab();
      case 'academic-year':
        return const SettingsAcademicYearTab();
      case 'bilingual':
        return const SettingsBilingualTab();
      case 'structure':
        return const SettingsStructureTab();
      case 'director-signature':
        return const SettingsDirectorSignatureTab();
      case 'features':
        return const SettingsFeaturesTab();
      case 'roles':
        return const SettingsRolesTab();
      case 'email':
        return const SettingsEmailTab();
      case 'whatsapp':
        return const SettingsWhatsappTab();
      case 'billing':
        return const SettingsBillingTab();
      case 'security':
        return const SettingsSecurityTab();
      case 'appareils':
        return const SettingsDevicesTab();
      default:
        return const SettingsIdentityTab();
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 1 — IDENTITÉ (source légale de vérité, versionnée)
// Sections web : Géolocalisation · Signature de direction · Versions ·
// 1. Informations Légales · 2. Contacts · 3. Adresse (Logo géré par branding).
// POST /settings/identity crée une nouvelle version (changeReason requis).
// ═══════════════════════════════════════════════════════════════════════════

class SettingsIdentityTab extends ConsumerStatefulWidget {
  const SettingsIdentityTab({super.key});

  @override
  ConsumerState<SettingsIdentityTab> createState() =>
      _SettingsIdentityTabState();
}

class _SettingsIdentityTabState extends ConsumerState<SettingsIdentityTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _success;

  Map<String, dynamic>? _profile;
  List<Map<String, dynamic>> _versions = const <Map<String, dynamic>>[];
  Map<String, dynamic>? _geo;

  final TextEditingController _schoolName = TextEditingController();
  final TextEditingController _schoolAcronym = TextEditingController();
  final TextEditingController _authorizationNumber = TextEditingController();
  final TextEditingController _foundationDate = TextEditingController();
  final TextEditingController _devise = TextEditingController();
  final TextEditingController _phonePrimary = TextEditingController();
  final TextEditingController _phoneSecondary = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _address = TextEditingController();
  final TextEditingController _city = TextEditingController();
  final TextEditingController _country = TextEditingController();
  String _schoolType = 'PRIVEE';
  final TextEditingController _changeReason = TextEditingController();

  // ⭐ 2026-12-18 — parité web Identité (champs ajoutés) : WhatsApp E.164,
  //    site web, département, code postal, fuseau horaire, monnaie, logo.
  final TextEditingController _whatsapp = TextEditingController();
  final TextEditingController _website = TextEditingController();
  final TextEditingController _department = TextEditingController();
  final TextEditingController _postalCode = TextEditingController();
  String _timezone = 'Africa/Porto-Novo';
  String _currency = 'XOF';
  String? _logoUrl;

  // ⭐ 2026-12-18 — Identité du niveau SECONDAIRE (override documents).
  final TextEditingController _secSchoolName = TextEditingController();
  final TextEditingController _secSchoolAcronym = TextEditingController();
  final TextEditingController _secSlogan = TextEditingController();
  final TextEditingController _secPhonePrimary = TextEditingController();
  final TextEditingController _secPhoneSecondary = TextEditingController();
  final TextEditingController _secEmail = TextEditingController();
  final TextEditingController _secAddress = TextEditingController();
  final TextEditingController _secCity = TextEditingController();
  final TextEditingController _secCountry = TextEditingController();
  // ⭐ 2026-12-18 — parité web §6 : WhatsApp, site web, département, code postal.
  final TextEditingController _secWhatsapp = TextEditingController();
  final TextEditingController _secWebsite = TextEditingController();
  final TextEditingController _secDepartment = TextEditingController();
  final TextEditingController _secPostalCode = TextEditingController();
  String? _secLogoUrl;
  bool _secondaryConfigured = false;
  bool _secondarySaving = false;

  // Géolocalisation.
  final TextEditingController _geoLat = TextEditingController();
  final TextEditingController _geoLng = TextEditingController();
  final TextEditingController _geoRadius = TextEditingController();
  bool _geoEnabled = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[
      _schoolName, _schoolAcronym, _authorizationNumber, _foundationDate,
      _devise, _phonePrimary, _phoneSecondary, _email, _address, _city,
      _country, _changeReason, _geoLat, _geoLng, _geoRadius,
      _whatsapp, _website, _department, _postalCode,
      _secSchoolName, _secSchoolAcronym, _secSlogan, _secPhonePrimary,
      _secPhoneSecondary, _secEmail, _secAddress, _secCity, _secCountry,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _success = null;
    });
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    try {
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.identity(),
        _repo!.identityHistory(limit: 20),
        _repo!.geolocation(),
      ]);
      if (!mounted) return;
      final Map<String, dynamic>? profile = res[0] as Map<String, dynamic>?;
      if (profile != null) {
        _fillForm(profile);
      }
      setState(() {
        _profile = profile;
        _versions = res[1] as List<Map<String, dynamic>>;
        _geo = res[2] as Map<String, dynamic>?;
        _loading = false;
        if (profile == null) {
          _error = 'Aucun profil d\u2019identité actif — renseignez les informations puis enregistrez une première version.';
        }
      });
      if (_geo != null) {
        setState(() {
          _geoLat.text = '${_geo?['latitude'] ?? ''}';
          _geoLng.text = '${_geo?['longitude'] ?? ''}';
          _geoRadius.text = '${_geo?['radiusMeters'] ?? _geo?['radius'] ?? 100}';
          _geoEnabled = _geo?['enabled'] == true ||
              _geo?['geolocationEnabled'] == true;
        });
      }
      // ⭐ 2026-12-18 — identité du niveau secondaire (override documents).
      await _fillSecondary();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  void _fillForm(Map<String, dynamic> p) {
    _schoolName.text = '${p['schoolName'] ?? ''}';
    _schoolAcronym.text = '${p['schoolAcronym'] ?? ''}';
    _schoolType = '${p['schoolType'] ?? 'PRIVEE'}';
    _authorizationNumber.text = '${p['authorizationNumber'] ?? ''}';
    _foundationDate.text =
        '${p['foundationDate'] ?? ''}'.split('T').first;
    // Le web mappe devise → slogan.
    _devise.text = '${p['slogan'] ?? p['devise'] ?? ''}';
    _phonePrimary.text = '${p['phonePrimary'] ?? ''}';
    _phoneSecondary.text = '${p['phoneSecondary'] ?? ''}';
    _email.text = '${p['email'] ?? ''}';
    _address.text = '${p['address'] ?? ''}';
    _city.text = '${p['city'] ?? ''}';
    _country.text = '${p['country'] ?? ''}';
    // ⭐ 2026-12-18 — champs de parité web.
    _whatsapp.text = '${p['whatsapp'] ?? ''}';
    _website.text = '${p['website'] ?? ''}';
    _department.text = '${p['department'] ?? ''}';
    _postalCode.text = '${p['postalCode'] ?? ''}';
    _timezone = '${p['timezone'] ?? 'Africa/Porto-Novo'}';
    _currency = '${p['currency'] ?? 'XOF'}';
    _logoUrl = (p['logoUrl'] as String?)?.trim().isEmpty ?? true ? null : p['logoUrl'] as String?;
  }

  Future<void> _fillSecondary() async {
    try {
      final Map<String, dynamic>? data = await _repo!.secondaryIdentity();
      if (!mounted) return;
      final bool configured = data?['configured'] == true;
      final Map<String, dynamic> profile =
          (data?['profile'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
      setState(() {
        _secondaryConfigured = configured;
        _secSchoolName.text = '${profile['schoolName'] ?? ''}';
        _secSchoolAcronym.text = '${profile['schoolAcronym'] ?? ''}';
        _secSlogan.text = '${profile['slogan'] ?? ''}';
        _secPhonePrimary.text = '${profile['phonePrimary'] ?? ''}';
        _secPhoneSecondary.text = '${profile['phoneSecondary'] ?? ''}';
        _secEmail.text = '${profile['email'] ?? ''}';
        _secAddress.text = '${profile['address'] ?? ''}';
        _secCity.text = '${profile['city'] ?? ''}';
        _secCountry.text = '${profile['country'] ?? ''}';
        _secWhatsapp.text = '${profile['whatsapp'] ?? profile['phoneWhatsapp'] ?? ''}';
        _secWebsite.text = '${profile['website'] ?? profile['siteWeb'] ?? ''}';
        _secDepartment.text = '${profile['department'] ?? profile['region'] ?? ''}';
        _secPostalCode.text = '${profile['postalCode'] ?? ''}';
        _secLogoUrl = (profile['logoUrl'] as String?)?.trim().isEmpty ?? true
            ? null
            : profile['logoUrl'] as String?;
      });
    } catch (_) {
      // Échec silencieux (comme le web) — identité partagée par défaut.
      if (mounted) setState(() => _secondaryConfigured = false);
    }
  }

  Future<void> _saveVersion() async {
    if (_changeReason.text.trim().isEmpty) {
      setState(() {
        _error = null;
        _success = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Veuillez indiquer la raison de la modification'),
        backgroundColor: HelmPalette.amber,
      ));
      return;
    }
    setState(() => _saving = true);
    try {
      final Map<String, dynamic>? created =
          await _repo!.createIdentityVersion(<String, dynamic>{
        'schoolName': _schoolName.text.trim(),
        'schoolAcronym': _schoolAcronym.text.trim(),
        'schoolType': _schoolType,
        'authorizationNumber': _authorizationNumber.text.trim(),
        'foundationDate': _foundationDate.text.trim(),
        'slogan': _devise.text.trim(),
        'phonePrimary': _phonePrimary.text.trim(),
        'phoneSecondary': _phoneSecondary.text.trim(),
        'email': _email.text.trim(),
        'address': _address.text.trim(),
        'city': _city.text.trim(),
        'country': _country.text.trim(),
        // ⭐ 2026-12-18 — champs de parité web identité.
        'whatsapp': _whatsapp.text.trim(),
        'website': _website.text.trim(),
        'department': _department.text.trim(),
        'postalCode': _postalCode.text.trim(),
        'timezone': _timezone,
        'currency': _currency,
        'logoUrl': _logoUrl ?? '',
        'changeReason': _changeReason.text.trim(),
      });
      if (!mounted) return;
      setState(() {
        _saving = false;
        _success = created != null
            ? 'Nouvelle version ${created['version'] ?? ''} créée'
            : null;
        if (created != null) {
          _profile = created;
          _fillForm(created);
          _changeReason.clear();
        }
      });
      if (created == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("Erreur lors de l'enregistrement"),
          backgroundColor: HelmPalette.crimson500,
        ));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_success ?? 'Enregistré'),
          backgroundColor: HelmPalette.emeraldDeep,
        ));
        await _load();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e'),
          backgroundColor: HelmPalette.crimson500,
        ));
      }
    }
  }

  Future<void> _restore(Map<String, dynamic> v) async {
    final String versionId = '${v['id'] ?? ''}';
    if (versionId.isEmpty) return;
    setState(() => _saving = true);
    final Map<String, dynamic>? restored = await _repo!
        .activateIdentityVersion(versionId, 'Restauration de la version ${v['version'] ?? ''}');
    if (!mounted) return;
    setState(() => _saving = false);
    if (restored != null) {
      setState(() {
        _profile = restored;
        _fillForm(restored);
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Version ${restored['version'] ?? ''} restaurée'),
        backgroundColor: HelmPalette.emeraldDeep,
      ));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Erreur lors de la restauration'),
        backgroundColor: HelmPalette.crimson500,
      ));
    }
  }

  Future<void> _saveGeo() async {
    setState(() => _saving = true);
    final bool ok = await _repo!.saveGeolocation(<String, dynamic>{
      'latitude': num.tryParse(_geoLat.text.replaceAll(',', '.')),
      'longitude': num.tryParse(_geoLng.text.replaceAll(',', '.')),
      'radiusMeters': num.tryParse(_geoRadius.text) ?? 100,
      'enabled': _geoEnabled,
    });
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Localisation GPS enregistrée — pointage géolocalisé des enseignants activé'
          : 'Erreur lors de la sauvegarde de la géolocalisation'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
  }

  // ── Logo officiel (image_picker → data URL base64, même pattern RH) ───────
  Future<void> _pickLogo() async {
    try {
      final ImagePicker picker = ImagePicker();
      final XFile? file = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 80,
        maxWidth: 1024,
      );
      if (file == null) return;
      final List<int> bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _logoUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Logo chargé — cliquez sur « Enregistrer l\'identité » pour le valider'),
        backgroundColor: HelmPalette.navy700,
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Impossible de traiter cette image : $e'),
          backgroundColor: HelmPalette.crimson500,
        ));
      }
    }
  }

  // ── Identité du niveau secondaire : enregistrement / suppression ─────────
  Future<void> _saveSecondary() async {
    if (_secSchoolName.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Le nom de l'établissement du secondaire est requis"),
        backgroundColor: HelmPalette.amber,
      ));
      return;
    }
    setState(() => _secondarySaving = true);
    final bool ok = await _repo!.saveSecondaryIdentity(<String, dynamic>{
      'schoolName': _secSchoolName.text.trim(),
      'schoolAcronym': _secSchoolAcronym.text.trim(),
      'slogan': _secSlogan.text.trim(),
      'phonePrimary': _secPhonePrimary.text.trim(),
      'phoneSecondary': _secPhoneSecondary.text.trim(),
      'email': _secEmail.text.trim(),
      'address': _secAddress.text.trim(),
      'city': _secCity.text.trim(),
      'country': _secCountry.text.trim(),
      'whatsapp': _secWhatsapp.text.trim(),
      'website': _secWebsite.text.trim(),
      'department': _secDepartment.text.trim(),
      'postalCode': _secPostalCode.text.trim(),
      'logoUrl': _secLogoUrl ?? '',
      'changeReason': "Configuration de l'identité du niveau secondaire",
    });
    if (!mounted) return;
    setState(() => _secondarySaving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Identité du niveau secondaire enregistrée'
          : "Erreur lors de l'enregistrement"),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    if (ok) await _fillSecondary();
  }

  Future<void> _deleteSecondary() async {
    setState(() => _secondarySaving = true);
    final bool ok = await _repo!
        .deleteSecondaryIdentity("Retour à l'identité unique");
    if (!mounted) return;
    setState(() => _secondarySaving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? "Identité secondaire supprimée — le secondaire partage l'identité de l'établissement"
          : 'Erreur lors de la suppression'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    if (ok) {
      setState(() {
        _secondaryConfigured = false;
        _secSchoolName.clear();
        _secSchoolAcronym.clear();
        _secSlogan.clear();
        _secPhonePrimary.clear();
        _secPhoneSecondary.clear();
        _secEmail.clear();
        _secAddress.clear();
        _secCity.clear();
        _secCountry.clear();
        _secLogoUrl = null;
      });
    }
  }

  Future<void> _pickSecondaryLogo() async {
    try {
      final ImagePicker picker = ImagePicker();
      final XFile? file = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 80,
        maxWidth: 1024,
      );
      if (file == null) return;
      final List<int> bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _secLogoUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Impossible de traiter cette image : $e'),
          backgroundColor: HelmPalette.crimson500,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 90, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 320, radius: 16),
        ],
      );
    }
    return _SettingsTabScaffold(
      onRefresh: _load,
      children: <Widget>[
        // ── Bandeau version (source légale de vérité) ──
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: HelmPalette.brandGradient,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'Source Légale de Vérité',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Identité institutionnelle versionnée',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.white.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text(
                    'v${_profile?['version'] ?? '—'}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                    ),
                  ),
                  if (_profile?['activatedAt'] != null)
                    Text(
                      '${'${_profile?['activatedAt'] ?? ''}'.split('T').first}',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Géolocalisation (pointage enseignants) ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Localisation GPS de l\u2019école'),
              const Text(
                'Pour le pointage géolocalisé des enseignants (Ma Présence).',
                style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'Latitude', controller: _geoLat),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Longitude', controller: _geoLng),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Rayon (m)', controller: _geoRadius),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Pointage géolocalisé activé',
                      style: const TextStyle(
                          fontSize: 12, color: HelmPalette.graphite700),
                    ),
                  ),
                  Switch(
                    value: _geoEnabled,
                    activeColor: HelmPalette.navySite,
                    onChanged: (bool v) => setState(() => _geoEnabled = v),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _saving ? null : _saveGeo,
                  icon: const Icon(Icons.save_outlined, size: 16),
                  label: const Text('Enregistrer la localisation',
                      style:
                          TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Ma signature de direction (PARITÉ WEB : carte de l'onglet
        //    Identité) — visible UNIQUEMENT si le compte est assigné directeur
        //    via le module RH → onglet Administration, périmètre STRICTEMENT
        //    limité aux niveaux de cette affectation (maternelle / primaire /
        //    secondaire). Invisible (SizedBox.shrink) sinon. ──
        const DirectorSignatureSection(hideWhenNotAllowed: true),
        const SizedBox(height: 12),

        // ── 1. Informations Légales ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: '1. Informations Légales'),
              _SettingsField(label: 'Nom officiel *', controller: _schoolName),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'Sigle', controller: _schoolAcronym),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Type',
                            style: _kLabelStyle),
                        const SizedBox(height: 5),
                        DropdownButtonFormField<String>(
                          value: _kSchoolTypes.contains(_schoolType)
                              ? _schoolType
                              : 'PRIVEE',
                          items: _kSchoolTypes
                              .map((String t) => DropdownMenuItem<String>(
                                    value: t,
                                    child: Text(_schoolTypeLabel(t),
                                        style: const TextStyle(fontSize: 12.5)),
                                  ))
                              .toList(),
                          onChanged: (String? v) =>
                              setState(() => _schoolType = v ?? 'PRIVEE'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'N° Autorisation',
                        controller: _authorizationNumber),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Date de création (AAAA-MM-JJ)',
                        controller: _foundationDate),
                  ),
                ],
              ),
              _SettingsField(label: 'Devise', controller: _devise),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── 2. Contacts ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: '2. Contacts'),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'Tél. principal', controller: _phonePrimary),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Tél. secondaire', controller: _phoneSecondary),
                  ),
                ],
              ),
              // ⭐ 2026-12-18 — parité web : WhatsApp E.164 + site web.
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'WhatsApp (E.164)',
                        controller: _whatsapp,
                        hint: '+229 97 12 34 56'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Site web',
                        controller: _website,
                        hint: 'https://www.ecole.bj'),
                  ),
                ],
              ),
              _SettingsField(label: 'E-mail', controller: _email),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── 3. Adresse / Localisation (parité web) ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: '3. Adresse / Localisation'),
              _SettingsField(label: 'Adresse complète', controller: _address),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(label: 'Ville', controller: _city),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Département / Région',
                        controller: _department,
                        hint: 'Ouémé'),
                  ),
                ],
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'Code postal',
                        controller: _postalCode,
                        hint: '01 BP 123'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Pays', controller: _country,
                        hint: 'BJ, TG, CI, SN, ML, NE, BF'),
                  ),
                ],
              ),
              // ⭐ 2026-12-18 — parité web : fuseau horaire + monnaie.
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Fuseau horaire',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.graphite700)),
                        const SizedBox(height: 5),
                        DropdownButtonFormField<String>(
                          value: _kTimezones.contains(_timezone)
                              ? _timezone
                              : 'Africa/Porto-Novo',
                          items: _kTimezones
                              .map((String tz) => DropdownMenuItem<String>(
                                    value: tz,
                                    child: Text(_timezoneLabel(tz),
                                        style: const TextStyle(fontSize: 12.5)),
                                  ))
                              .toList(),
                          onChanged: (String? v) =>
                              setState(() => _timezone = v ?? 'Africa/Porto-Novo'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Monnaie',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.graphite700)),
                        const SizedBox(height: 5),
                        DropdownButtonFormField<String>(
                          value: _kCurrencies.contains(_currency)
                              ? _currency
                              : 'XOF',
                          items: _kCurrencies
                              .map((String cur) => DropdownMenuItem<String>(
                                    value: cur,
                                    child: Text(_currencyLabel(cur),
                                        style: const TextStyle(fontSize: 12.5)),
                                  ))
                              .toList(),
                          onChanged: (String? v) =>
                              setState(() => _currency = v ?? 'XOF'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── 4. Branding officiel (logo) — ⭐ parité web 2026-12-18 ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: '4. Branding officiel'),
              Row(
                children: <Widget>[
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: HelmPalette.borderLight,
                          style: BorderStyle.solid),
                    ),
                    child: _logoUrl != null && _logoUrl!.startsWith('data:')
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.memory(
                              base64Decode(_logoUrl!.split(',').last),
                              fit: BoxFit.contain,
                            ),
                          )
                        : _logoUrl != null && _logoUrl!.isNotEmpty
                            ? const Icon(Icons.image_outlined,
                                size: 28, color: HelmPalette.graphite500)
                            : const Icon(Icons.image_outlined,
                                size: 28, color: Colors.grey),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Logo officiel',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite900)),
                        const SizedBox(height: 6),
                        OutlinedButton.icon(
                          onPressed: _pickLogo,
                          icon: const Icon(Icons.upload_outlined, size: 16),
                          label: const Text('Téléverser',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                "Cachets et signatures : configurés par niveau scolaire dans le module RH → onglet Administration (Cachets officiels).",
                style: TextStyle(fontSize: 10, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── 5. Aperçu document officiel — ⭐ parité web 2026-12-18 ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: '5. Aperçu document officiel'),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: HelmPalette.cloud,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (_logoUrl != null &&
                            _logoUrl!.startsWith('data:')) ...<Widget>[
                          Image.memory(
                            base64Decode(_logoUrl!.split(',').last),
                            width: 44,
                            height: 44,
                            fit: BoxFit.contain,
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                _schoolName.text.isEmpty
                                    ? "Nom de l'établissement"
                                    : _schoolName.text,
                                style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
                                    color: HelmPalette.navy900),
                              ),
                              if (_schoolAcronym.text.isNotEmpty)
                                Text('(${_schoolAcronym.text})',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: HelmPalette.graphite500)),
                              Text(
                                _devise.text.isEmpty
                                    ? "Devise de l'établissement"
                                    : _devise.text,
                                style: const TextStyle(
                                    fontSize: 10,
                                    fontStyle: FontStyle.italic,
                                    color: HelmPalette.graphite500),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 16),
                    Text(
                      'Adresse : ${_address.text.isEmpty ? "-" : _address.text}, ${_city.text.isEmpty ? "-" : _city.text}  ·  Tél : ${_phonePrimary.text.isEmpty ? "-" : _phonePrimary.text}  ·  E-mail : ${_email.text.isEmpty ? "-" : _email.text}  ·  N° Auth. : ${_authorizationNumber.text.isEmpty ? "-" : _authorizationNumber.text}',
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── 6. Identité du niveau SECONDaire (override documents) — ⭐ parité
        //    web 2026-12-18 : écoles combinées dont le secondaire porte un nom,
        //    des contacts et un logo DIFFÉRENTS (bulletins, reçus, PV, cartes).
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: SectionHeader(
                        title: '6. Identité du niveau Secondaire'),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: _secondaryConfigured
                          ? const Color(0xFFECFDF5)
                          : HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: _secondaryConfigured
                            ? const Color(0xFFA7F3D0)
                            : HelmPalette.borderLight,
                      ),
                    ),
                    child: Text(
                      _secondaryConfigured
                          ? 'Identité propre configurée'
                          : 'Identité partagée (mat./pri.)',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: _secondaryConfigured
                            ? const Color(0xFF047857)
                            : HelmPalette.graphite500,
                      ),
                    ),
                  ),
                ],
              ),
              const Text(
                "Pour les écoles dont le secondaire porte un nom différent. Ces informations remplacent celles de l'établissement UNIQUEMENT sur les documents du secondaire (bulletins, reçus, listes, PV, cartes scolaires, économat).",
                style: TextStyle(
                    fontSize: 10, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 8),
              _SettingsField(
                  label: 'Nom du secondaire *',
                  controller: _secSchoolName,
                  hint: "Collège d'Enseignement Général de Porto-Novo"),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'Sigle', controller: _secSchoolAcronym,
                        hint: 'CEG PN'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Devise / slogan', controller: _secSlogan),
                  ),
                ],
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'Téléphone principal',
                        controller: _secPhonePrimary),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Téléphone secondaire',
                        controller: _secPhoneSecondary),
                  ),
                ],
              ),
              _SettingsField(label: 'E-mail officiel', controller: _secEmail),
              // ⭐ 2026-12-18 — parité web : WhatsApp + site web du secondaire.
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'WhatsApp (E.164)', controller: _secWhatsapp),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Site web', controller: _secWebsite),
                  ),
                ],
              ),
              _SettingsField(
                  label: 'Adresse complète', controller: _secAddress),
              Row(
                children: <Widget>[
                  Expanded(
                    child:
                        _SettingsField(label: 'Ville', controller: _secCity),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Département', controller: _secDepartment),
                  ),
                ],
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'Code postal', controller: _secPostalCode),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Pays', controller: _secCountry),
                  ),
                ],
              ),
              // Logo du secondaire (optionnel).
              Row(
                children: <Widget>[
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: _secLogoUrl != null &&
                            _secLogoUrl!.startsWith('data:')
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.memory(
                              base64Decode(_secLogoUrl!.split(',').last),
                              fit: BoxFit.contain,
                            ),
                          )
                        : const Icon(Icons.image_outlined,
                            size: 22, color: Colors.grey),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickSecondaryLogo,
                      icon: const Icon(Icons.upload_outlined, size: 15),
                      label: const Text('Logo du secondaire (optionnel)',
                          style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: HelmPalette.navySite,
                      ),
                      onPressed:
                          _secondarySaving ? null : _saveSecondary,
                      icon: _secondarySaving
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white))
                          : const Icon(Icons.save_outlined, size: 16),
                      label: const Text(
                          'Enregistrer l\'identité du secondaire',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
              if (_secondaryConfigured) ...<Widget>[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed:
                        _secondarySaving ? null : _deleteSecondary,
                    icon: const Icon(Icons.undo_outlined,
                        size: 15, color: HelmPalette.crimson500),
                    label: const Text(
                        'Réutiliser l\'identité maternelle/primaire',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.crimson500)),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Raison + sauvegarde (nouvelle version) ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Enregistrer une nouvelle version'),
              _SettingsField(
                  label: 'Raison de la modification *',
                  controller: _changeReason,
                  hint: 'Ex : mise à jour du numéro de téléphone'),
              const SizedBox(height: 4),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: HelmPalette.navySite,
                ),
                onPressed: _saving ? null : _saveVersion,
                icon: _saving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined, size: 16),
                label: const Text('Enregistrer l\u2019identité',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Historique des versions ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Historique des versions'),
              if (_versions.isEmpty)
                const EmptyState(
                    message: 'Aucune version antérieure.',
                    icon: Icons.history_outlined)
              else
                ..._versions.map((Map<String, dynamic> v) {
                  final bool active =
                      v['isActive'] == true ||
                          '${v['id'] ?? ''}' == '${_profile?['id'] ?? ''}';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: active
                          ? const Color(0xFFECFDF5)
                          : HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: active
                            ? const Color(0xFFA7F3D0)
                            : HelmPalette.borderLight,
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Text(
                                    'v${v['version'] ?? '?'}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                      color: HelmPalette.graphite900,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${v['schoolName'] ?? ''}',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          color: HelmPalette.graphite700),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${'${v['createdAt'] ?? ''}'.split('T').first}'
                                ' · ${v['changeReason'] ?? '—'}',
                                style: const TextStyle(
                                    fontSize: 10,
                                    color: HelmPalette.graphite500),
                              ),
                            ],
                          ),
                        ),
                        if (!active)
                          TextButton(
                            onPressed: _saving ? null : () => _restore(v),
                            child: const Text('Restaurer',
                                style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.navy700)),
                          )
                        else
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: HelmPalette.emeraldDeep,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'Active',
                              style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white),
                            ),
                          ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }
}

const List<String> _kSchoolTypes = <String>[
  'PUBLIQUE', 'PRIVEE', 'CONFESSIONNELLE', 'INSTITUT', 'UNIVERSITE',
];

String _schoolTypeLabel(String code) {
  switch (code) {
    case 'PUBLIQUE':
      return 'Publique';
    case 'PRIVEE':
      return 'Privée';
    case 'CONFESSIONNELLE':
      return 'Confessionnelle';
    case 'INSTITUT':
      return 'Institut';
    case 'UNIVERSITE':
      return 'Université';
    default:
      return code;
  }
}

/// ⭐ 2026-12-18 — parité web Identité : fuseaux horaires + monnaies de la
/// sous-région (miroir du sélecteur web — settings/page.tsx).
const List<String> _kTimezones = <String>[
  'Africa/Porto-Novo', 'Africa/Lome', 'Africa/Abidjan',
];

String _timezoneLabel(String code) {
  switch (code) {
    case 'Africa/Porto-Novo':
      return 'BJ — Porto-Novo (UTC+1)';
    case 'Africa/Lome':
      return 'TG — Lomé (UTC+0)';
    case 'Africa/Abidjan':
      return 'CI — Abidjan (UTC+0)';
    default:
      return code;
  }
}

const List<String> _kCurrencies = <String>['XOF', 'EUR'];

String _currencyLabel(String code) {
  switch (code) {
    case 'XOF':
      return 'XOF - Franc CFA (F CFA)';
    case 'EUR':
      return 'EUR - Euro (€)';
    default:
      return code;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 3 — ANNÉE SCOLAIRE (CRUD + activation + clôture + duplication)
// ═══════════════════════════════════════════════════════════════════════════

class SettingsAcademicYearTab extends ConsumerStatefulWidget {
  const SettingsAcademicYearTab({super.key});

  @override
  ConsumerState<SettingsAcademicYearTab> createState() =>
      _SettingsAcademicYearTabState();
}

class _SettingsAcademicYearTabState
    extends ConsumerState<SettingsAcademicYearTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  List<Map<String, dynamic>> _years = const <Map<String, dynamic>>[];
  Map<String, dynamic>? _activeYear;

  // ── Périodes académiques (miroir web — trimestres / semestres / séquences) ──
  String? _periodYearId;
  List<Map<String, dynamic>> _periods = const <Map<String, dynamic>>[];
  bool _periodBusy = false;
  bool _showNewPeriod = false;
  String? _editingPeriodId;
  final TextEditingController _pName = TextEditingController();
  String _pType = 'TRIMESTER';
  final TextEditingController _pOrder = TextEditingController();
  final TextEditingController _pStart = TextEditingController();
  final TextEditingController _pEnd = TextEditingController();

  // ── Calendrier scolaire (section fusionnée — miroir SchoolCalendarConfigSection)
  Map<String, dynamic> _cal = <String, dynamic>{};
  bool _calCustom = false;
  bool _calSaving = false;
  bool _calResetting = false;

  final TextEditingController _label = TextEditingController();
  final TextEditingController _startDate = TextEditingController();
  final TextEditingController _endDate = TextEditingController();

  // ⭐ 2026-12-18 — édition des dates d'une année (parité web) :
  //    Pré-rentrée · Rentrée officielle · Début (activités) · Fin (dernier jour).
  String? _editingYearId;
  final TextEditingController _ePreEntry = TextEditingController();
  final TextEditingController _eOfficial = TextEditingController();
  final TextEditingController _eStart = TextEditingController();
  final TextEditingController _eEnd = TextEditingController();
  bool _savingYearDates = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _label.dispose();
    _startDate.dispose();
    _endDate.dispose();
    _pName.dispose();
    _pOrder.dispose();
    _pStart.dispose();
    _pEnd.dispose();
    _ePreEntry.dispose();
    _eOfficial.dispose();
    _eStart.dispose();
    _eEnd.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    try {
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.academicYears(),
        _repo!.activeAcademicYear(),
        _repo!.schoolCalendarConfig(),
      ]);
      if (!mounted) return;
      setState(() {
        _years = res[0] as List<Map<String, dynamic>>;
        _activeYear = res[1] as Map<String, dynamic>?;
        final Map<String, dynamic>? calRes = res[2] as Map<String, dynamic>?;
        _cal = (calRes?['config'] as Map<String, dynamic>?) ?? <String, dynamic>{};
        _calCustom = calRes?['isCustom'] == true;
        _loading = false;
      });
      // Périodes de l'année sélectionnée (défaut : année ACTIVE — miroir web).
      _periodYearId ??= _activeYear?['id']?.toString();
      await _reloadPeriods();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  Future<void> _reloadPeriods() async {
    final String? yearId = _periodYearId;
    if (yearId == null || yearId.isEmpty || _repo == null) return;
    final List<Map<String, dynamic>> periods =
        await _repo!.academicPeriods(yearId);
    if (!mounted) return;
    setState(() => _periods = periods);
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Périodes — miroir handleCreatePeriod / handleActivatePeriod /
  // handleClosePeriod / handleCreateDefaultPeriods / handleSavePeriodEdit.
  // ═══════════════════════════════════════════════════════════════════════

  void _snackMsg(String msg, bool ok) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
  }

  // ═══════════════════════════════════════════════════════════════════════
  // ⭐ 2026-12-18 — Édition des dates d'une année (miroir
  //    handleSaveAcademicYearDates web : preEntryDate, officialStartDate,
  //    startDate, endDate → PUT /settings/academic-years/:id).
  // ═══════════════════════════════════════════════════════════════════════
  void _openEditYearDates(Map<String, dynamic> y) {
    setState(() {
      _editingYearId = '${y['id'] ?? ''}';
      _ePreEntry.text = '${y['preEntryDate'] ?? ''}'.split('T').first;
      _eOfficial.text =
          '${y['officialStartDate'] ?? y['startDate'] ?? ''}'.split('T').first;
      _eStart.text = '${y['startDate'] ?? ''}'.split('T').first;
      _eEnd.text = '${y['endDate'] ?? ''}'.split('T').first;
    });
  }

  void _cancelEditYearDates() {
    setState(() => _editingYearId = null);
  }

  Future<void> _saveYearDates() async {
    final String? yearId = _editingYearId;
    if (yearId == null || yearId.isEmpty) return;
    setState(() => _savingYearDates = true);
    try {
      final bool ok = await _repo!.updateAcademicYear(yearId, <String, dynamic>{
        if (_ePreEntry.text.trim().isNotEmpty)
          'preEntryDate': _ePreEntry.text.trim(),
        if (_eOfficial.text.trim().isNotEmpty)
          'officialStartDate': _eOfficial.text.trim(),
        if (_eStart.text.trim().isNotEmpty)
          'startDate': _eStart.text.trim(),
        if (_eEnd.text.trim().isNotEmpty)
          'endDate': _eEnd.text.trim(),
      });
      if (!mounted) return;
      setState(() {
        _savingYearDates = false;
        if (ok) _editingYearId = null;
      });
      _snackMsg(
          ok ? 'Dates de l\'année enregistrées' : "Erreur lors de l'enregistrement des dates",
          ok);
      if (ok) await _load();
    } catch (e) {
      if (mounted) {
        setState(() => _savingYearDates = false);
        _snackMsg('Erreur : $e', false);
      }
    }
  }

  void _startNewPeriod() {
    setState(() {
      _editingPeriodId = null;
      _showNewPeriod = true;
      _pName.clear();
      _pType = 'TRIMESTER';
      _pOrder.text = '${_periods.length + 1}';
      // Dates par défaut = bornes de l'année sélectionnée (miroir web).
      for (final Map<String, dynamic> y in _years) {
        if ('${y['id']}' == _periodYearId) {
          _pStart.text = '${y['startDate'] ?? ''}'.split('T').first;
          _pEnd.text = '${y['endDate'] ?? ''}'.split('T').first;
          break;
        }
      }
    });
  }

  void _startEditPeriod(Map<String, dynamic> p) {
    setState(() {
      _editingPeriodId = '${p['id']}';
      _showNewPeriod = true;
      _pName.text = '${p['name'] ?? ''}';
      _pType = '${p['type'] ?? 'TRIMESTER'}';
      _pOrder.text = '${p['periodOrder'] ?? 1}';
      _pStart.text = '${p['startDate'] ?? ''}'.split('T').first;
      _pEnd.text = '${p['endDate'] ?? ''}'.split('T').first;
    });
  }

  void _cancelPeriodForm() {
    setState(() {
      _showNewPeriod = false;
      _editingPeriodId = null;
      _pName.clear();
      _pType = 'TRIMESTER';
      _pStart.clear();
      _pEnd.clear();
    });
  }

  Future<void> _submitPeriodForm() async {
    final String name = _pName.text.trim();
    if (name.isEmpty || _pStart.text.trim().isEmpty || _pEnd.text.trim().isEmpty) {
      _snackMsg('Nom et dates début/fin requis.', false);
      return;
    }
    setState(() => _periodBusy = true);
    final Map<String, dynamic> body = <String, dynamic>{
      'name': name,
      'type': _pType,
      'periodOrder': int.tryParse(_pOrder.text.trim()) ?? 1,
      'startDate': _pStart.text.trim(),
      'endDate': _pEnd.text.trim(),
    };
    final bool ok = _editingPeriodId != null
        ? await _repo!.updateAcademicPeriod(_editingPeriodId!, body)
        : await _repo!.createAcademicPeriod(_periodYearId!, body);
    if (!mounted) return;
    setState(() => _periodBusy = false);
    _snackMsg(
        _editingPeriodId != null
            ? 'Période modifiée.'
            : 'Période créée.',
        ok);
    if (ok) {
      _cancelPeriodForm();
      await _reloadPeriods();
    }
  }

  Future<void> _activatePeriod(String id) async {
    setState(() => _periodBusy = true);
    final bool ok = await _repo!.activateAcademicPeriod(id);
    if (!mounted) return;
    setState(() => _periodBusy = false);
    _snackMsg('Période activée.', ok);
    if (ok) await _reloadPeriods();
  }

  Future<void> _closePeriod(String id) async {
    setState(() => _periodBusy = true);
    final bool ok = await _repo!.closeAcademicPeriod(id);
    if (!mounted) return;
    setState(() => _periodBusy = false);
    _snackMsg(
        'Période clôturée. Les notes et absences ne pourront plus être '
        'modifiées.',
        ok);
    if (ok) await _reloadPeriods();
  }

  Future<void> _createDefaultPeriods() async {
    setState(() => _periodBusy = true);
    final bool ok = await _repo!.createDefaultAcademicPeriods(_periodYearId!);
    if (!mounted) return;
    setState(() => _periodBusy = false);
    _snackMsg(
        "Les 3 trimestres ont été créés. Vous pouvez les modifier ou en "
        'ajouter d\u2019autres.',
        ok);
    if (ok) await _reloadPeriods();
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Calendrier scolaire — miroir handleSave / handleReset.
  // ═══════════════════════════════════════════════════════════════════════

  Future<void> _saveCalendar() async {
    setState(() => _calSaving = true);
    final bool ok = await _repo!.updateSchoolCalendarConfig(_cal);
    if (!mounted) return;
    setState(() {
      _calSaving = false;
      _calCustom = ok ? true : _calCustom;
    });
    _snackMsg(
        ok
            ? 'Configuration du calendrier enregistrée. Les nouvelles années '
                'scolaires utiliseront ces règles.'
            : "Erreur lors de l'enregistrement",
        ok);
  }

  Future<void> _resetCalendar() async {
    setState(() => _calResetting = true);
    final bool ok = await _repo!.resetSchoolCalendarConfig();
    if (!mounted) return;
    setState(() => _calResetting = false);
    if (ok) {
      final Map<String, dynamic>? res = await _repo!.schoolCalendarConfig();
      if (!mounted) return;
      setState(() {
        _cal = (res?['config'] as Map<String, dynamic>?) ?? <String, dynamic>{};
        _calCustom = res?['isCustom'] == true;
      });
    }
    _snackMsg(
        ok
            ? 'Configuration réinitialisée aux valeurs par défaut (Bénin).'
            : "Erreur lors de la réinitialisation",
        ok);
  }

  int _calInt(String key, int def) {
    final dynamic v = _cal[key];
    return v is int ? v : (v is num ? v.toInt() : def);
  }

  Future<void> _create() async {
    if (_label.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Le libellé de l\u2019année est requis (ex : 2026-2027)'),
        backgroundColor: HelmPalette.amber,
      ));
      return;
    }
    setState(() => _saving = true);
    final Map<String, dynamic>? created = await _repo!.createAcademicYear(
        <String, dynamic>{
      'label': _label.text.trim(),
      'startDate': _startDate.text.trim(),
      'endDate': _endDate.text.trim(),
    });
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (created != null) {
        _label.clear();
        _startDate.clear();
        _endDate.clear();
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(created != null
          ? 'Année scolaire créée'
          : "Erreur lors de la création de l'année"),
      backgroundColor:
          created != null ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _action(String id, Future<bool> Function() call, String okMsg) async {
    setState(() => _saving = true);
    final bool ok = await call();
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? okMsg : 'Action échouée'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 260, radius: 16),
        ],
      );
    }
    return _SettingsTabScaffold(
      onRefresh: _load,
      children: <Widget>[
        // ── Année active ──
        if (_activeYear != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFA7F3D0)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.verified_outlined,
                    size: 18, color: Color(0xFF047857)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Année active : ${_activeYear?['label'] ?? '—'}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF047857),
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),

        // ── Liste des années ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Années scolaires'),
              if (_years.isEmpty)
                const EmptyState(
                    message: 'Aucune année scolaire enregistrée.',
                    icon: Icons.calendar_month_outlined)
              else
                ..._years.map((Map<String, dynamic> y) =>
                    _YearTile(this, y).build()),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _saving
                      ? null
                      : () => _action(
                          '', () => _repo!.generateNextYear(),
                          'Année suivante générée (N+1) avec classes et périodes'),
                  icon: const Icon(Icons.auto_awesome, size: 15),
                  label: const Text('Générer l\u2019année suivante (N+1)',
                      style: TextStyle(
                          fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Périodes académiques (miroir web — trimestres / semestres) ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Périodes académiques'),
              const Text(
                'Définissez les trimestres, semestres ou séquences pour les '
                'notes, bulletins et statistiques. Une seule période peut être '
                'active à la fois.',
                style: TextStyle(
                    fontSize: 10.5, height: 1.4, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 8),
              if (_years.isNotEmpty) ...<Widget>[
                const Text('Année scolaire',
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite700)),
                const SizedBox(height: 4),
                DropdownButtonFormField<String>(
                  value: _periodYearId,
                  isDense: true,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: HelmPalette.borderLight),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: HelmPalette.borderLight),
                    ),
                  ),
                  items: _years
                      .map((Map<String, dynamic> y) =>
                          DropdownMenuItem<String>(
                            value: '${y['id'] ?? ''}',
                            child: Text('${y['label'] ?? 'Année'}',
                                style: const TextStyle(fontSize: 12)),
                          ))
                      .toList(),
                  onChanged: (String? v) {
                    setState(() {
                      _periodYearId = v;
                      _showNewPeriod = false;
                      _editingPeriodId = null;
                    });
                    _reloadPeriods();
                  },
                ),
                const SizedBox(height: 10),
              ],
              if (_periods.isEmpty) ...<Widget>[
                const Text('Aucune période pour cette année.',
                    style: TextStyle(
                        fontSize: 11, color: HelmPalette.graphite500)),
                const SizedBox(height: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: HelmPalette.navySite),
                  onPressed: _periodBusy || _periodYearId == null
                      ? null
                      : _createDefaultPeriods,
                  icon: _periodBusy
                      ? const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.calendar_view_month, size: 15),
                  label: const Text('Créer les 3 trimestres par défaut',
                      style: TextStyle(
                          fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 4),
                const Text(
                    'Ou ajoutez une période manuellement avec le bouton ci-dessous.',
                    style: TextStyle(fontSize: 9.5, color: Color(0xFF94A3B8))),
              ] else ...<Widget>[
                ..._periods
                    .map((Map<String, dynamic> p) => _PeriodTile(this, p).build()),
              ],
              const SizedBox(height: 8),
              if (!_showNewPeriod)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _periodBusy ? null : _startNewPeriod,
                    icon: const Icon(Icons.date_range, size: 15),
                    label: const Text('Ajouter une période',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                )
              else ...<Widget>[
                Text(
                  _editingPeriodId != null
                      ? 'Modifier la période'
                      : 'Nouvelle période',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900)),
                const SizedBox(height: 6),
                _SettingsField(
                    label: 'Nom *', controller: _pName, hint: 'ex. Trimestre 1'),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _pType,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Type',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: const <DropdownMenuItem<String>>[
                          DropdownMenuItem<String>(
                              value: 'TRIMESTER', child: Text('Trimestre')),
                          DropdownMenuItem<String>(
                              value: 'SEMESTER', child: Text('Semestre')),
                          DropdownMenuItem<String>(
                              value: 'SEQUENCE', child: Text('Séquence')),
                          DropdownMenuItem<String>(
                              value: 'CUSTOM', child: Text('Personnalisé')),
                        ],
                        onChanged: (String? v) =>
                            setState(() => _pType = v ?? 'TRIMESTER'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SettingsField(
                          label: 'Ordre',
                          controller: _pOrder,
                          hint: '1'),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _SettingsField(
                          label: 'Début (AAAA-MM-JJ) *',
                          controller: _pStart),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SettingsField(
                          label: 'Fin (AAAA-MM-JJ) *', controller: _pEnd),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: HelmPalette.navySite),
                      onPressed: _periodBusy ? null : _submitPeriodForm,
                      icon: _periodBusy
                          ? const SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.save_outlined, size: 15),
                      label: Text(
                          _editingPeriodId != null ? 'Enregistrer' : 'Créer',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _periodBusy ? null : _cancelPeriodForm,
                      child: const Text('Annuler',
                          style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Configuration du calendrier scolaire (fusionnée — miroir web) ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Configuration du calendrier scolaire'),
              const Text(
                "Personnalisez les règles de calcul automatique des dates de "
                "l'année scolaire et des trimestres. Par défaut, le système "
                'utilise le calendrier type Bénin (sept→juin, T1 sept→déc, '
                'T2 janv→mars, T3 avr→juin).',
                style: TextStyle(
                    fontSize: 10.5, height: 1.4, color: HelmPalette.graphite500),
              ),
              if (_calCustom) ...<Widget>[
                const SizedBox(height: 4),
                StatusBadge(
                    label: 'Configuration personnalisée',
                    bg: const Color(0xFFDBEAFE),
                    fg: const Color(0xFF1E40AF)),
              ],
              const SizedBox(height: 8),
              _CalDropdown(
                label: 'Mois de début',
                value: _calInt('startMonth', 8),
                items: kMonthsFr,
                onChanged: (int v) => setState(() => _cal['startMonth'] = v),
              ),
              _CalDropdown(
                label: 'Jour pré-rentrée',
                value: _calInt('preEntryDayOfWeek', 1),
                items: kDaysFr,
                onChanged: (int v) =>
                    setState(() => _cal['preEntryDayOfWeek'] = v),
              ),
              _CalNumber(
                label: 'N° semaine pré-rentrée',
                value: _calInt('preEntryWeekNumber', 2),
                onChanged: (int v) =>
                    setState(() => _cal['preEntryWeekNumber'] = v),
              ),
              _CalNumber(
                label: 'Décalage rentrée (semaines)',
                value: _calInt('entryWeekOffset', 1),
                onChanged: (int v) =>
                    setState(() => _cal['entryWeekOffset'] = v),
              ),
              _CalDropdown(
                label: 'Mois de fin',
                value: _calInt('endMonth', 5),
                items: kMonthsFr,
                onChanged: (int v) => setState(() => _cal['endMonth'] = v),
              ),
              _CalDropdown(
                label: 'Jour de fin (dernier du mois)',
                value: _calInt('endDayOfWeek', 5),
                items: kDaysFr,
                onChanged: (int v) => setState(() => _cal['endDayOfWeek'] = v),
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _CalDropdown(
                      label: 'Fin T1 — Mois',
                      value: _calInt('quarter1EndMonth', 11),
                      items: kMonthsFr,
                      onChanged: (int v) =>
                          setState(() => _cal['quarter1EndMonth'] = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _CalNumber(
                      label: 'Fin T1 — Jour',
                      value: _calInt('quarter1EndDay', 31),
                      onChanged: (int v) =>
                          setState(() => _cal['quarter1EndDay'] = v),
                    ),
                  ),
                ],
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _CalDropdown(
                      label: 'Fin T2 — Mois',
                      value: _calInt('quarter2EndMonth', 2),
                      items: kMonthsFr,
                      onChanged: (int v) =>
                          setState(() => _cal['quarter2EndMonth'] = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _CalNumber(
                      label: 'Fin T2 — Jour',
                      value: _calInt('quarter2EndDay', 31),
                      onChanged: (int v) =>
                          setState(() => _cal['quarter2EndDay'] = v),
                    ),
                  ),
                ],
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _CalDropdown(
                      label: 'Fin T3 — Mois',
                      value: _calInt('quarter3EndMonth', 5),
                      items: kMonthsFr,
                      onChanged: (int v) =>
                          setState(() => _cal['quarter3EndMonth'] = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _CalNumber(
                      label: 'Fin T3 — Jour',
                      value: _calInt('quarter3EndDay', 30),
                      onChanged: (int v) =>
                          setState(() => _cal['quarter3EndDay'] = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: HelmPalette.navySite),
                    onPressed: _calSaving ? null : _saveCalendar,
                    icon: _calSaving
                        ? const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.save_outlined, size: 15),
                    label: Text(
                        _calSaving
                            ? 'Enregistrement...'
                            : 'Enregistrer la configuration',
                        style: const TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                  if (_calCustom) ...<Widget>[
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: _calResetting ? null : _resetCalendar,
                      icon: const Icon(Icons.restart_alt, size: 15),
                      label: Text(
                          _calResetting
                              ? 'Réinitialisation...'
                              : 'Réinitialiser aux valeurs par défaut',
                          style: const TextStyle(
                              fontSize: 10.5, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Création ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Créer une année scolaire'),
              _SettingsField(
                  label: 'Libellé *', controller: _label, hint: '2026-2027'),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(
                        label: 'Début (AAAA-MM-JJ)', controller: _startDate),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Fin (AAAA-MM-JJ)', controller: _endDate),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              FilledButton.icon(
                style:
                    FilledButton.styleFrom(backgroundColor: HelmPalette.navySite),
                onPressed: _saving ? null : _create,
                icon: _saving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.add, size: 16),
                label: const Text('Créer l\u2019année',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _YearTile {
  const _YearTile(this.state, this.year);

  final _SettingsAcademicYearTabState state;
  final Map<String, dynamic> year;

  Widget build() {
    final Map<String, dynamic> y = year;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${y['label'] ?? 'Année'}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              if (y['isActive'] == true)
                StatusBadge(
                    label: 'Active',
                    bg: const Color(0xFFDCFCE7),
                    fg: const Color(0xFF166534))
              else if (y['status'] == 'CLOSED')
                StatusBadge(
                    label: 'Clôturée',
                    bg: const Color(0xFFFEF3C7),
                    fg: const Color(0xFF92400E))
              else
                StatusBadge(
                    label: '${y['status'] ?? 'Planifiée'}',
                    bg: const Color(0xFFF1F5F9),
                    fg: const Color(0xFF475569)),
            ],
          ),
          const SizedBox(height: 4),
          // ⭐ 2026-12-18 — parité web : toutes les dates de l'année affichées.
          Text(
            'Pré-rentrée : ${'${y['preEntryDate'] ?? ''}'.split('T').first.isEmpty ? '—' : '${y['preEntryDate'] ?? ''}'.split('T').first}'
            ' · Rentrée : ${'${y['officialStartDate'] ?? y['startDate'] ?? ''}'.split('T').first.isEmpty ? '—' : '${y['officialStartDate'] ?? y['startDate'] ?? ''}'.split('T').first}'
            ' · Fin : ${'${y['endDate'] ?? ''}'.split('T').first.isEmpty ? '—' : '${y['endDate'] ?? ''}'.split('T').first}',
            style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: <Widget>[
              _MiniActionBtn(
                label: 'Dates',
                icon: Icons.edit_calendar_outlined,
                onTap: () => state._openEditYearDates(y),
              ),
              if (y['isActive'] != true && y['status'] != 'CLOSED')
                _MiniActionBtn(
                  label: 'Activer',
                  icon: Icons.check_circle_outline,
                  onTap: () => state._action(
                      '${y['id'] ?? ''}',
                      () => state._repo!.activateAcademicYear('${y['id'] ?? ''}'),
                      'Année ${y['label'] ?? ''} activée'),
                ),
              _MiniActionBtn(
                label: 'Dupliquer',
                icon: Icons.copy_outlined,
                onTap: () => state._action(
                    '${y['id'] ?? ''}',
                    () => state._repo!.duplicateAcademicYear('${y['id'] ?? ''}'),
                    'Année dupliquée (périodes incluses)'),
              ),
              if (y['isActive'] != true)
                _MiniActionBtn(
                  label: 'Clôturer',
                  icon: Icons.lock_outline,
                  danger: true,
                  onTap: () => state._action(
                      '${y['id'] ?? ''}',
                      () => state._repo!.closeAcademicYear('${y['id'] ?? ''}'),
                      'Année ${y['label'] ?? ''} clôturée'),
                ),
            ],
          ),
          // ⭐ 2026-12-18 — formulaire d'édition des dates (inline, miroir web).
          if (state._editingYearId == '${y['id'] ?? ''}') ...<Widget>[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Modifier les dates — ${y['label'] ?? ''}',
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900),
                  ),
                  const SizedBox(height: 8),
                  _SettingsField(
                      label: 'Pré-rentrée (AAAA-MM-JJ)',
                      controller: state._ePreEntry,
                      hint: '2026-09-14'),
                  _SettingsField(
                      label: 'Rentrée officielle (AAAA-MM-JJ)',
                      controller: state._eOfficial,
                      hint: '2026-09-21'),
                  _SettingsField(
                      label: 'Début des activités (AAAA-MM-JJ)',
                      controller: state._eStart),
                  _SettingsField(
                      label: 'Fin — dernier jour de classe (AAAA-MM-JJ)',
                      controller: state._eEnd),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                              backgroundColor: HelmPalette.navySite),
                          onPressed: state._savingYearDates
                              ? null
                              : state._saveYearDates,
                          icon: state._savingYearDates
                              ? const SizedBox(
                                  width: 13,
                                  height: 13,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white))
                              : const Icon(Icons.save_outlined, size: 15),
                          label: const Text('Enregistrer',
                              style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: state._savingYearDates
                            ? null
                            : state._cancelEditYearDates,
                        child: const Text('Annuler',
                            style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700)),
                      ),
                    ],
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

// ── Tuile période (miroir de la ligne web : nom, type, dates, badges
//    Active/Clôturée, actions Modifier / Activer / Clôturer) ──
class _PeriodTile {
  const _PeriodTile(this.state, this.period);

  final _SettingsAcademicYearTabState state;
  final Map<String, dynamic> period;

  String get _typeLabel => switch ('${period['type'] ?? 'TRIMESTER'}') {
        'TRIMESTER' => 'Trimestre',
        'SEMESTER' => 'Semestre',
        'SEQUENCE' => 'Séquence',
        'CUSTOM' => 'Personnalisé',
        final String other => other,
      };

  Widget build() {
    final Map<String, dynamic> p = period;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p['isActive'] == true
            ? const Color(0xFFEFF6FF)
            : (p['isClosed'] == true ? const Color(0xFFF9FAFB) : Colors.white),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: p['isActive'] == true
              ? const Color(0xFF2563EB)
              : HelmPalette.borderLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${p['name'] ?? 'Période'}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              StatusBadge(
                  label: _typeLabel,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8)),
              if (p['isActive'] == true) ...<Widget>[
                const SizedBox(width: 4),
                StatusBadge(
                    label: 'Active',
                    bg: const Color(0xFFDCFCE7),
                    fg: const Color(0xFF166534)),
              ],
              if (p['isClosed'] == true) ...<Widget>[
                const SizedBox(width: 4),
                StatusBadge(
                    label: 'Clôturée',
                    bg: const Color(0xFFF1F5F9),
                    fg: const Color(0xFF475569)),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Ordre ${p['periodOrder'] ?? 1} · '
            '${'${p['startDate'] ?? ''}'.split('T').first} → '
            '${'${p['endDate'] ?? ''}'.split('T').first}',
            style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: <Widget>[
              if (p['isClosed'] != true)
                _MiniActionBtn(
                  label: 'Modifier',
                  icon: Icons.edit_outlined,
                  onTap: () => state._startEditPeriod(p),
                ),
              if (p['isActive'] != true && p['isClosed'] != true)
                _MiniActionBtn(
                  label: 'Activer',
                  icon: Icons.check_circle_outline,
                  onTap: () => state._activatePeriod('${p['id'] ?? ''}'),
                ),
              if (p['isClosed'] != true)
                _MiniActionBtn(
                  label: 'Clôturer',
                  icon: Icons.lock_outline,
                  danger: true,
                  onTap: () => state._closePeriod('${p['id'] ?? ''}'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Mois / jours FR (miroir MONTHS_FR + DAYS_FR web) ──
const List<String> kMonthsFr = <String>[
  'Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin',
  'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre',
];
const List<String> kDaysFr = <String>[
  'Dimanche', 'Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi',
];

/// Champ calendrier : menu déroulant (mois / jour de semaine).
class _CalDropdown extends StatelessWidget {
  const _CalDropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final int value;
  final List<String> items;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 150,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: HelmPalette.graphite700)),
          ),
          Expanded(
            child: DropdownButtonFormField<int>(
              value: value.clamp(0, items.length - 1),
              isDense: true,
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
              ),
              items: <int>[
                for (int i = 0; i < items.length; i++) i,
              ]
                  .map((int i) => DropdownMenuItem<int>(
                        value: i,
                        child: Text(items[i],
                            style: const TextStyle(fontSize: 11.5)),
                      ))
                  .toList(),
              onChanged: (int? v) {
                if (v != null) onChanged(v);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Champ calendrier numérique (semaines / jours du mois).
class _CalNumber extends StatelessWidget {
  const _CalNumber({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(label,
                style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: HelmPalette.graphite700)),
          ),
          SizedBox(
            width: 80,
            child: TextField(
              keyboardType: TextInputType.number,
              controller: TextEditingController(text: '$value'),
              textAlign: TextAlign.center,
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
              ),
              onChanged: (String v) {
                final int? n = int.tryParse(v.trim());
                if (n != null) onChanged(n);
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 4 — BILINGUE (activation + migration + impact facturation)
// ═══════════════════════════════════════════════════════════════════════════

class SettingsBilingualTab extends ConsumerStatefulWidget {
  const SettingsBilingualTab({super.key});

  @override
  ConsumerState<SettingsBilingualTab> createState() =>
      _SettingsBilingualTabState();
}

class _SettingsBilingualTabState extends ConsumerState<SettingsBilingualTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, dynamic>? _settings;
  Map<String, dynamic>? _migration;
  Map<String, dynamic>? _impact;
  // ⭐ 2026-12-18 — parité web onglet Bilingue : flux OTP d'activation
  //    sécurisée + statut d'expiration + création de la structure EN.
  Map<String, dynamic>? _expiry;
  final TextEditingController _otpCtrl = TextEditingController();
  bool _requestingOtp = false;
  bool _busySeed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _otpCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    try {
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.bilingual(),
        _repo!.bilingualCheckMigration(),
        _repo!.bilingualBillingImpact(),
        _repo!.bilingualExpiryStatus(),
      ]);
      if (!mounted) return;
      setState(() {
        _settings = res[0] as Map<String, dynamic>?;
        _migration = res[1] as Map<String, dynamic>?;
        _impact = res[2] as Map<String, dynamic>?;
        _expiry = res[3] as Map<String, dynamic>?;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  Future<void> _toggle(bool enabled) async {
    setState(() => _saving = true);
    final bool ok =
        await _repo!.saveBilingual(<String, dynamic>{'enabled': enabled});
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? (enabled
              ? 'Mode bilingue activé — structure EN (Nursery/Primary) miroir de la structure FR'
              : 'Mode bilingue désactivé')
          : 'Erreur lors de la mise à jour'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ Demande d'un code OTP (envoyé à YEHI OR Tech après paiement).
  Future<void> _requestOtp() async {
    setState(() => _requestingOtp = true);
    final bool ok = await _repo!.requestBilingualOtp();
    final Map<String, dynamic>? st = await _repo!.bilingualExpiryStatus();
    if (!mounted) return;
    setState(() {
      _requestingOtp = false;
      if (st != null) _expiry = st;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Code OTP envoyé à YEHI OR Tech (s.akpovitohou@gmail.com). Contactez-les après paiement pour obtenir le code.'
          : 'Erreur lors de l\'envoi du code OTP'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
  }

  /// ⭐ Vérifie le code OTP saisi puis active le bilingue (payload.otpCode).
  Future<void> _verifyAndEnable() async {
    final String code = _otpCtrl.text.trim();
    if (code.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Saisissez le code OTP à 6 chiffres'),
        backgroundColor: HelmPalette.crimson500,
      ));
      return;
    }
    setState(() => _saving = true);
    final bool ok = await _repo!.saveBilingual(
        <String, dynamic>{'enabled': true, 'otpCode': code});
    final Map<String, dynamic>? st = await _repo!.bilingualExpiryStatus();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _otpCtrl.clear();
      if (st != null) _expiry = st;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Mode bilingue activé — structure EN (Nursery/Primary) créée'
          : 'Code OTP invalide ou erreur lors de l\'activation'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ Crée la structure EN (seed manuel — miroir bouton web).
  Future<void> _seedEnStructure() async {
    setState(() => _busySeed = true);
    final bool ok = await _repo!.seedEnStructure();
    if (!mounted) return;
    setState(() => _busySeed = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Structure EN (Nursery/Primary) créée — resynchronisez les données depuis le portail web si nécessaire'
          : 'Erreur lors de la création de la structure EN'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 200, radius: 16)],
      );
    }
    final bool enabled =
        _settings?['enabled'] == true || _settings?['isBilingual'] == true;
    final bool notYetEnabled = !enabled;
    final bool otpPending = _expiry?['otpPending'] == true;
    final bool isExpired = _expiry?['isExpired'] == true;
    final dynamic rawDays = _expiry?['daysUntilExpiry'];
    final int? daysLeft = rawDays is int ? rawDays : null;
    return _SettingsTabScaffold(
      onRefresh: _load,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Mode bilingue (FR / EN)'),
              const Text(
                'L\u2019activation crée automatiquement la structure EN '
                '(Nursery/Primary) miroir de la structure FR. Activez le '
                'bilingue AVANT de configurer la structure pédagogique.',
                style: TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500, height: 1.45),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          enabled ? 'Bilingue activé' : 'Bilingue désactivé',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w900,
                            color: enabled
                                ? const Color(0xFF047857)
                                : HelmPalette.graphite700,
                          ),
                        ),
                        if (_impact != null &&
                            (_impact?['additionalPrice'] != null ||
                                _impact?['additionalCost'] != null))
                          Text(
                            'Impact facturation : ${_impact?['additionalPrice'] ?? _impact?['additionalCost']}',
                            style: const TextStyle(
                                fontSize: 10.5, color: HelmPalette.graphite500),
                          ),
                      ],
                    ),
                  ),
                  Switch(
                    value: enabled,
                    activeColor: HelmPalette.navySite,
                    onChanged: _saving ? null : _toggle,
                  ),
                ],
              ),
              if (_migration != null &&
                  _migration?['migrationNeeded'] == true) ...<Widget>[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: const Text(
                    'Migration recommandée : la structure FR existe déjà — '
                    'activez le bilingue puis lancez la synchronisation EN '
                    'depuis le portail web pour aligner les données.',
                    style: TextStyle(
                        fontSize: 10.5, color: Color(0xFF92400E), height: 1.45),
                  ),
                ),
              ],
            ],
          ),
        ),
        // ⭐ BANDEAU D'EXPIRATION (miroir web) — le backend désactive
        //    automatiquement le bilingue à l'expiration.
        if (enabled && isExpired)
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.timer_off, size: 16, color: Color(0xFFB91C1C)),
                    const SizedBox(width: 6),
                    const Text('Mode bilingue EXPIRÉ',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: Color(0xFFB91C1C))),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'La période payée est terminée — le mode bilingue a été désactivé automatiquement. Rapprochez-vous de YEHI OR Tech pour le renouveler.',
                  style: TextStyle(fontSize: 10.5, color: Color(0xFF7F1D1D), height: 1.45),
                ),
              ],
            ),
          )
        else if (enabled && daysLeft != null)
          HelmCard(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Expire dans $daysLeft jour(s) — renouvellement auprès de YEHI OR Tech.',
              style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
            ),
          ),
        // ⭐ FLUX OTP (miroir web — activation sécurisée) : visible quand
        //    l\'utilisateur veut activer ET que ce n\'est pas encore activé.
        if (notYetEnabled || otpPending)
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Activation sécurisée par code OTP'),
                const Text(
                  'Le mode bilingue est payant. Effectuez le paiement auprès de '
                  'YEHI OR Tech, demandez le code OTP puis saisissez-le ici.',
                  style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500, height: 1.45),
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextFormField(
                        controller: _otpCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        decoration: const InputDecoration(
                          hintText: 'Code OTP (6 chiffres)',
                          counterText: '',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PedaButton(
                      label: _requestingOtp ? 'Envoi…' : 'Demander un code',
                      icon: Icons.mark_email_unread_outlined,
                      onPressed: _requestingOtp ? null : _requestOtp,
                    ),
                  ],
                ),
                if (otpPending) ...<Widget>[
                  const SizedBox(height: 6),
                  const Text('Un code OTP est en attente — saisissez-le ci-dessus.',
                      style: TextStyle(fontSize: 10.5, color: Color(0xFF92400E))),
                ],
                const SizedBox(height: 8),
                PedaButton(
                  label: _saving ? 'Vérification…' : 'Vérifier et activer le bilingue',
                  icon: Icons.verified_outlined,
                  onPressed: _saving ? null : _verifyAndEnable,
                ),
              ],
            ),
          ),
        // ⭐ CRÉATION MANUELLE DE LA STRUCTURE EN (miroir bouton web).
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Structure EN (Nursery / Primary)'),
              const Text(
                'Crée (ou recrée) la structure pédagogique anglophone miroir de la '
                'structure FR — utile après une activation ou une resynchronisation.',
                style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500, height: 1.45),
              ),
              const SizedBox(height: 10),
              PedaButton(
                label: _busySeed ? 'Création…' : 'Créer la structure EN',
                icon: Icons.public,
                onPressed: _busySeed ? null : _seedEnStructure,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 5 — STRUCTURE (structure pédagogique + activation des niveaux)
// ═══════════════════════════════════════════════════════════════════════════

class SettingsStructureTab extends ConsumerStatefulWidget {
  const SettingsStructureTab({super.key});

  @override
  ConsumerState<SettingsStructureTab> createState() =>
      _SettingsStructureTabState();
}

class _SettingsStructureTabState extends ConsumerState<SettingsStructureTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, dynamic>? _structure;
  List<Map<String, dynamic>> _series = const <Map<String, dynamic>>[];
  // ⭐ 2026-12-18 — parité web onglet Structure : initialisation, CRUD séries,
  //    classes officielles par année et sections physiques A/B/C.
  List<Map<String, dynamic>> _classrooms = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _sections = const <Map<String, dynamic>>[];
  bool _busyInit = false;
  bool _busySeries = false;
  bool _busyClassroom = false;
  bool _busySections = false;
  final TextEditingController _newSeriesName = TextEditingController();
  String? _newSeriesLevelId;
  final TextEditingController _newClassName = TextEditingController();
  String? _newClassLevelId;
  String? _newClassCycle;
  final TextEditingController _newSectionClassId = TextEditingController();
  final TextEditingController _newSectionCount = TextEditingController(text: '2');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _newSeriesName.dispose();
    _newClassName.dispose();
    _newSectionClassId.dispose();
    _newSectionCount.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    try {
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.pedagogicalStructure(),
        _repo!.educationSeries(),
        _repo!.educationClassrooms(
            ref.read(academicYearProvider).yearId ?? ''),
        _repo!.classSections(ref.read(academicYearProvider).yearId ?? ''),
      ]);
      if (!mounted) return;
      setState(() {
        _structure = res[0] as Map<String, dynamic>?;
        _series = res[1] as List<Map<String, dynamic>>;
        _classrooms = res[2] as List<Map<String, dynamic>>;
        _sections = res[3] as List<Map<String, dynamic>>;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  List<Map<String, dynamic>> _levels() {
    final dynamic raw = _structure?['levels'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return const <Map<String, dynamic>>[];
  }

  /// ⭐ Initialiser la structure par défaut (miroir bouton web).
  Future<void> _initializeStructure() async {
    if (_busyInit) return;
    setState(() => _busyInit = true);
    final bool ok = await _repo!.initializeEducationStructure();
    if (!mounted) return;
    setState(() => _busyInit = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Structure pédagogique par défaut créée'
          : 'Erreur lors de l\'initialisation de la structure'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ CRUD séries — création { name, levelId }.
  Future<void> _createSeries() async {
    final String name = _newSeriesName.text.trim();
    if (name.isEmpty || _busySeries) return;
    setState(() => _busySeries = true);
    final bool ok = await _repo!.createEducationSeries(<String, dynamic>{
      'name': name,
      if (_newSeriesLevelId != null) 'levelId': _newSeriesLevelId,
    });
    if (!mounted) return;
    setState(() {
      _busySeries = false;
      if (ok) _newSeriesName.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Série créée' : 'Erreur lors de la création de la série'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ CRUD séries — suppression (refusée si classes liées).
  Future<void> _deleteSeries(String id) async {
    final bool ok = await _repo!.deleteEducationSeries(id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Série supprimée'
          : 'Suppression refusée — des classes utilisent cette série'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ Classes officielles par année — création { name, levelId, cycle? }.
  Future<void> _createClassroom() async {
    final String name = _newClassName.text.trim();
    if (name.isEmpty || _busyClassroom) return;
    setState(() => _busyClassroom = true);
    final bool ok = await _repo!.createEducationClassroom(<String, dynamic>{
      'name': name,
      if (_newClassLevelId != null) 'levelId': _newClassLevelId,
      if (_newClassCycle != null) 'cycle': _newClassCycle,
      'academicYearId': ref.read(academicYearProvider).yearId ?? '',
    });
    if (!mounted) return;
    setState(() {
      _busyClassroom = false;
      if (ok) _newClassName.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Classe officielle créée' : 'Erreur lors de la création de la classe'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ Classes officielles — suppression (refusée si élèves liés).
  Future<void> _deleteClassroom(String id) async {
    final bool ok = await _repo!.deleteEducationClassroom(id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Classe supprimée'
          : 'Suppression refusée — réaffectez les élèves d\'abord'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ Sections physiques — création multiple (CE1 A, CE1 B…).
  Future<void> _createSections() async {
    final String classId = _newSectionClassId.text.trim();
    final int count = int.tryParse(_newSectionCount.text.trim()) ?? 0;
    if (classId.isEmpty || count < 1 || count > 30 || _busySections) return;
    setState(() => _busySections = true);
    final bool ok = await _repo!.createClassSections(<String, dynamic>{
      'officialClassId': classId,
      'count': count,
      'academicYearId': ref.read(academicYearProvider).yearId ?? '',
    });
    if (!mounted) return;
    setState(() => _busySections = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? '$count section(s) créée(s)'
          : 'Erreur lors de la création des sections'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ Sections — suppression individuelle.
  Future<void> _deleteSection(String id) async {
    final bool ok = await _repo!.deleteClassSection(id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Section supprimée'
          : 'Suppression refusée — réaffectez les élèves d\'abord'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ Synchronisation des sections (crée les sections manquantes).
  Future<void> _syncSections() async {
    if (_busySections) return;
    setState(() => _busySections = true);
    final bool ok = await _repo!
        .syncClassSections(ref.read(academicYearProvider).yearId ?? '');
    if (!mounted) return;
    setState(() => _busySections = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Sections synchronisées avec les classes officielles'
          : 'Erreur lors de la synchronisation'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _toggleLevel(Map<String, dynamic> level, bool enabled) async {
    final String id = '${level['id'] ?? ''}';
    if (id.isEmpty) return;
    setState(() => _saving = true);
    final bool ok = await _repo!.setLevelEnabled(id, enabled);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Niveau ${level['name'] ?? level['code'] ?? ''} ${enabled ? 'activé' : 'désactivé'}'
          : 'Erreur lors de la mise à jour du niveau'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 240, radius: 16)],
      );
    }
    final List<Map<String, dynamic>> levels = _levels();
    return _SettingsTabScaffold(
      onRefresh: _load,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Niveaux scolaires'),
              const Text(
                'Activez ou désactivez les niveaux de l\u2019école. Les niveaux '
                'désactivés disparaissent des sélecteurs de tous les modules '
                '(examens, élèves, finances…).',
                style: TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500, height: 1.45),
              ),
              const SizedBox(height: 10),
              if (levels.isEmpty)
                Column(
                  children: <Widget>[
                    const EmptyState(
                        message:
                            'Structure non configurée — initialisez la structure par défaut ci-dessous.',
                        icon: Icons.account_tree_outlined),
                    const SizedBox(height: 8),
                    PedaButton(
                      label: _busyInit ? 'Initialisation…' : 'Initialiser la structure par défaut',
                      icon: Icons.account_tree_outlined,
                      onPressed: _busyInit ? null : _initializeStructure,
                    ),
                  ],
                )
              else
                ...levels.map((Map<String, dynamic> level) {
                  final bool enabled = level['enabled'] != false &&
                      level['isActive'] != false;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${level['name'] ?? level['label'] ?? level['code'] ?? 'Niveau'}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900,
                                ),
                              ),
                              if (level['grades'] is List &&
                                  (level['grades'] as List).isNotEmpty)
                                Text(
                                  'Classes : ${(level['grades'] as List).whereType<Map<String, dynamic>>().map((g) => '${g['code'] ?? g['name'] ?? ''}').join(', ')}',
                                  style: const TextStyle(
                                      fontSize: 10,
                                      color: HelmPalette.graphite500),
                                ),
                            ],
                          ),
                        ),
                        Switch(
                          value: enabled,
                          activeColor: HelmPalette.navySite,
                          onChanged: _saving
                              ? null
                              : (bool v) => _toggleLevel(level, v),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
        if (_series.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Séries (Secondaire)'),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final Map<String, dynamic> s in _series)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(999),
                          border:
                              Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              '${s['code'] ?? s['name'] ?? '—'}',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy700,
                              ),
                            ),
                            const SizedBox(width: 6),
                            // ⭐ Suppression d'une série (miroir web).
                            InkWell(
                              onTap: () =>
                                  _deleteSeries('${s['id'] ?? ''}'),
                              child: const Icon(Icons.close,
                                  size: 13, color: Color(0xFF1D4ED8)),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                // ⭐ Création d'une série (miroir web).
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _newSeriesName,
                        decoration: const InputDecoration(
                          hintText: 'Nouvelle série (ex : C, D, A1…)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PedaButton(
                      label: _busySeries ? '…' : 'Ajouter',
                      icon: Icons.add,
                      onPressed: _busySeries ? null : _createSeries,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        // ⭐ CLASSES OFFICIELLES PAR ANNÉE (CRUD — miroir web).
        ...<Widget>[
          const SizedBox(height: 12),
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Classe officielle par année'),
                Text(
                  _classrooms.isEmpty
                      ? 'Aucune classe officielle pour l\'année active.'
                      : '${_classrooms.length} classe(s) officielle(s) pour l\'année active.',
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 8),
                ..._classrooms.take(40).map((Map<String, dynamic> c) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${c['name'] ?? c['label'] ?? '—'}${c['cycle'] != null ? ' (${c['cycle']})' : ''}',
                            style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.graphite900),
                          ),
                        ),
                        InkWell(
                          onTap: () => _deleteClassroom('${c['id'] ?? ''}'),
                          child: const Icon(Icons.delete_outline,
                              size: 15, color: Color(0xFFB91C1C)),
                        ),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _newClassName,
                        decoration: const InputDecoration(
                          hintText: 'Nouvelle classe (ex : CE1, 6ème…)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PedaButton(
                      label: _busyClassroom ? '…' : 'Ajouter',
                      icon: Icons.add,
                      onPressed: _busyClassroom ? null : _createClassroom,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        // ⭐ SECTIONS PHYSIQUES PAR CLASSE (miroir web — A/B/C, création
        //    multiple + suppression + synchronisation).
        ...<Widget>[
          const SizedBox(height: 12),
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Expanded(
                        child: SectionHeader(title: 'Sections par classe (A/B/C)')),
                    InkWell(
                      onTap: _busySections ? null : _syncSections,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFA7F3D0)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (_busySections)
                              const SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2))
                            else
                              const Icon(Icons.sync, size: 13, color: Color(0xFF047857)),
                            const SizedBox(width: 5),
                            const Text('Synchroniser',
                                style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF047857))),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  _sections.isEmpty
                      ? 'Aucune section physique — synchronisez ou créez-en.'
                      : '${_sections.length} section(s) physique(s).',
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 6),
                ..._sections.take(40).map((Map<String, dynamic> sec) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 5),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${sec['officialClass']?['name'] ?? sec['officialClassName'] ?? 'Classe'}'
                            ' — ${sec['name'] ?? sec['label'] ?? 'Section'}'
                            '${sec['capacity'] != null ? ' (${sec['capacity']} places)' : ''}',
                            style: const TextStyle(
                                fontSize: 11, color: HelmPalette.graphite900),
                          ),
                        ),
                        InkWell(
                          onTap: () => _deleteSection('${sec['id'] ?? ''}'),
                          child: const Icon(Icons.delete_outline,
                              size: 14, color: Color(0xFFB91C1C)),
                        ),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 8),
                // Création multiple : classe + nombre de sections.
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _newSectionClassId,
                        decoration: const InputDecoration(
                          hintText: 'ID de la classe officielle',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 64,
                      child: TextField(
                        controller: _newSectionCount,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'N°',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PedaButton(
                      label: _busySections ? '…' : 'Créer',
                      icon: Icons.add,
                      onPressed: _busySections ? null : _createSections,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Widgets partagés du module Paramètres.
// ═══════════════════════════════════════════════════════════════════════════

const TextStyle _kLabelStyle = TextStyle(
  fontSize: 10.5,
  fontWeight: FontWeight.w800,
  color: HelmPalette.graphite700,
);

/// Squelette commun des onglets : ListView aérée + responsive (max 640).
class _SettingsTabScaffold extends StatelessWidget {
  const _SettingsTabScaffold({required this.children, this.onRefresh});

  final List<Widget> children;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh ?? () async {},
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double maxW =
              constraints.maxWidth.isFinite ? constraints.maxWidth : 640;
          final double contentW = maxW > 656 ? 640 : maxW;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: <Widget>[
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentW),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Champ texte étiqueté (libellé web exact).
class _SettingsField extends StatelessWidget {
  const _SettingsField({
    required this.label,
    required this.controller,
    this.hint,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: _kLabelStyle),
          const SizedBox(height: 5),
          TextFormField(
            controller: controller,
            style: const TextStyle(fontSize: 12.5),
            decoration: InputDecoration(hintText: hint),
          ),
        ],
      ),
    );
  }
}

/// Bouton d'action compact (Activer / Dupliquer / Clôturer…).
class _MiniActionBtn extends StatelessWidget {
  const _MiniActionBtn({
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final Color color =
        danger ? HelmPalette.crimson500 : HelmPalette.navy700;
    return Material(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 12.5, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
