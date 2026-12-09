import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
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
  List<({String id, String label, IconData icon})> get _visibleTabs =>
      kSettingsTabs
          .where((({String id, String label, IconData icon}) t) =>
              t.id != 'director-signature' ||
              _directorSignatureAllowed != false)
          .toList();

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
              _SettingsField(label: 'E-mail', controller: _email),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── 3. Adresse ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: '3. Adresse'),
              _SettingsField(label: 'Adresse', controller: _address),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SettingsField(label: 'Ville', controller: _city),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SettingsField(
                        label: 'Pays', controller: _country),
                  ),
                ],
              ),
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

  final TextEditingController _label = TextEditingController();
  final TextEditingController _startDate = TextEditingController();
  final TextEditingController _endDate = TextEditingController();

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
      ]);
      if (!mounted) return;
      setState(() {
        _years = res[0] as List<Map<String, dynamic>>;
        _activeYear = res[1] as Map<String, dynamic>?;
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
          Text(
            '${'${y['startDate'] ?? ''}'.split('T').first} → ${'${y['endDate'] ?? ''}'.split('T').first}',
            style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: <Widget>[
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

  @override
  void initState() {
    super.initState();
    _load();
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
      ]);
      if (!mounted) return;
      setState(() {
        _settings = res[0] as Map<String, dynamic>?;
        _migration = res[1] as Map<String, dynamic>?;
        _impact = res[2] as Map<String, dynamic>?;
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

  @override
  void initState() {
    super.initState();
    _load();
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
      ]);
      if (!mounted) return;
      setState(() {
        _structure = res[0] as Map<String, dynamic>?;
        _series = res[1] as List<Map<String, dynamic>>;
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
                const EmptyState(
                    message:
                        'Structure non configurée — initialisez-la depuis le portail web (Structure).',
                    icon: Icons.account_tree_outlined)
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
                        child: Text(
                          '${s['code'] ?? s['name'] ?? '—'}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy700,
                          ),
                        ),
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
