import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../pedagogy/pedagogy_shared.dart' show PedaButton;
import '../../../shared/widgets/helm_widgets.dart';
import 'settings_repository.dart';
import 'settings_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglets d'accès du module PARAMÈTRES :
//   • Modules            — feature flags (GET/POST /settings/features/...)
//   • Rôles              — RBAC (rôles + attribution par utilisateur)
//   • Sécurité           — politique de mots de passe, 2FA, sessions
//   • Appareils autorisés — appareils connectés + historique de connexions
// Réplique des onglets web équivalents (mêmes endpoints, mêmes labels).
// ═══════════════════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 7 — MODULES (feature flags)
// ═══════════════════════════════════════════════════════════════════════════

class SettingsFeaturesTab extends ConsumerStatefulWidget {
  const SettingsFeaturesTab({super.key});

  @override
  ConsumerState<SettingsFeaturesTab> createState() =>
      _SettingsFeaturesTabState();
}

class _SettingsFeaturesTabState extends ConsumerState<SettingsFeaturesTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  List<Map<String, dynamic>> _features = const <Map<String, dynamic>>[];
  bool _busyAll = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// ⭐ 2026-12-18 — TOGGLE GLOBAL « Tous les modules affichés »
  ///    (miroir web — POST /settings/features/enable-all | disable-all).
  Future<void> _toggleAll(bool enable) async {
    if (_busyAll) return;
    setState(() => _busyAll = true);
    final bool ok =
        enable ? await _repo!.enableAllFeatures() : await _repo!.disableAllFeatures();
    if (!mounted) return;
    setState(() => _busyAll = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? (enable
              ? 'Tous les modules affichés sont activés'
              : 'Tous les modules affichés sont désactivés')
          : 'Erreur lors de l\'opération globale'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    try {
      final List<Map<String, dynamic>> rows = await _repo!.features();
      if (!mounted) return;
      setState(() {
        _features = rows;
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

  Future<void> _toggle(Map<String, dynamic> f, bool enable) async {
    final String code =
        '${f['code'] ?? f['featureCode'] ?? f['key'] ?? ''}';
    if (code.isEmpty) return;
    setState(() => _saving = true);
    final bool ok = enable
        ? await _repo!.enableFeature(code)
        : await _repo!.disableFeature(code);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Module ${f['name'] ?? code} ${enable ? 'activé' : 'désactivé'}'
          : 'Erreur lors de la mise à jour du module'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 280, radius: 16)],
      );
    }
    return _TabScaffold(
      onRefresh: _load,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Modules de l\u2019application'),
              const Text(
                'Activez ou désactivez les modules pour votre établissement. '
                'Les modules désactivés disparaissent du shell pour tous les '
                'utilisateurs de l\u2019école.',
                style: TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500, height: 1.45),
              ),
              const SizedBox(height: 10),
              // ⭐ TOGGLE GLOBAL (miroir web « Tous les modules affichés »).
              Row(
                children: <Widget>[
                  Expanded(
                    child: PedaButton(
                      label: _busyAll ? '…' : 'Tout afficher',
                      icon: Icons.visibility,
                      onPressed: _busyAll ? null : () => _toggleAll(true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: PedaButton(
                      label: _busyAll ? '…' : 'Tout masquer',
                      icon: Icons.visibility_off,
                      onPressed: _busyAll ? null : () => _toggleAll(false),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_features.isEmpty)
                const EmptyState(
                    message: 'Aucun module retourné par l\u2019API.',
                    icon: Icons.toggle_off_outlined)
              else
                ..._features.map((Map<String, dynamic> f) {
                  final bool enabled = f['enabled'] == true ||
                      f['isEnabled'] == true ||
                      f['active'] == true;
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
                                '${f['name'] ?? f['label'] ?? f['code'] ?? 'Module'}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900,
                                ),
                              ),
                              if (f['description'] != null)
                                Text(
                                  '${f['description']}',
                                  style: const TextStyle(
                                      fontSize: 10,
                                      color: HelmPalette.graphite500,
                                      height: 1.35),
                                ),
                            ],
                          ),
                        ),
                        Switch(
                          value: enabled,
                          activeColor: HelmPalette.navySite,
                          onChanged:
                              _saving ? null : (bool v) => _toggle(f, v),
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

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 8 — RÔLES (RBAC : sous-onglets Rôles | Utilisateurs)
// ═══════════════════════════════════════════════════════════════════════════

class SettingsRolesTab extends ConsumerStatefulWidget {
  const SettingsRolesTab({super.key});

  @override
  ConsumerState<SettingsRolesTab> createState() => _SettingsRolesTabState();
}

class _SettingsRolesTabState extends ConsumerState<SettingsRolesTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _subTab = 'roles'; // roles | users

  List<Map<String, dynamic>> _roles = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _users = const <Map<String, dynamic>>[];
  // ⭐ 2026-12-18 — parité web onglet Rôles : matrice des permissions
  //    (édition PUT /settings/roles/:id/permissions) + initialisation RBAC.
  List<Map<String, dynamic>> _permissions = const <Map<String, dynamic>>[];
  String? _editingRoleId;
  Set<String> _pendingPermissionIds = <String>{};
  bool _busyMatrix = false;
  bool _busyInit = false;
  // Utilisateur en cours d'édition des rôles.
  String? _editingUserId;
  final Set<String> _pendingRoleIds = <String>{};

  final TextEditingController _newRoleName = TextEditingController();
  final TextEditingController _newRoleDescription = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _newRoleName.dispose();
    _newRoleDescription.dispose();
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
        _repo!.roles(),
        _repo!.usersWithRoles(),
        _repo!.permissions(),
      ]);
      if (!mounted) return;
      setState(() {
        _roles = res[0] as List<Map<String, dynamic>>;
        _users = res[1] as List<Map<String, dynamic>>;
        _permissions = res[2] as List<Map<String, dynamic>>;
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

  String _roleDisplayName(dynamic role) {
    if (role is Map<String, dynamic>) {
      return '${role['displayName'] ?? role['label'] ?? role['name'] ?? 'Rôle'}';
    }
    return '$role';
  }

  List<String> _userRoleIds(Map<String, dynamic> u) {
    final dynamic urs = u['userRoles'];
    if (urs is List) {
      return urs
          .whereType<Map<String, dynamic>>()
          .map((ur) => ur['role'] is Map<String, dynamic>
              ? '${(ur['role'] as Map<String, dynamic>)['id'] ?? ''}'
              : '')
          .where((String id) => id.isNotEmpty)
          .toList();
    }
    return <String>[];
  }

  /// ⭐ Ouvre la matrice des permissions d'un rôle (checkboxes par permission,
  ///    groupées par préfixe module — miroir de la matrice web).
  void _openPermissionMatrix(Map<String, dynamic> role) {
    final String roleId = '${role['id'] ?? ''}';
    final dynamic permRaw = role['permissions'] ?? role['rolePermissions'];
    final Set<String> current = <String>{};
    if (permRaw is List) {
      for (final dynamic p in permRaw) {
        if (p is Map<String, dynamic>) {
          final String id = '${p['permissionId'] ?? p['id'] ?? p['permission']?['id'] ?? ''}';
          if (id.isNotEmpty) current.add(id);
        }
      }
    }
    if (current.isEmpty) {
      // Certains backends renvoient les permissions comme chaînes de codes.
      final dynamic codes = role['permissionCodes'] ?? role['permissionKeys'];
      if (codes is List) {
        current.addAll(codes.map((dynamic c) => '$c'));
      }
    }
    setState(() {
      _editingRoleId = roleId;
      _pendingPermissionIds = current;
    });
  }

  /// ⭐ Sauvegarde la matrice (PUT /settings/roles/:id/permissions).
  Future<void> _savePermissionMatrix() async {
    final String? roleId = _editingRoleId;
    if (roleId == null || _busyMatrix) return;
    setState(() => _busyMatrix = true);
    final bool ok = await _repo!
        .updateRolePermissions(roleId, _pendingPermissionIds.toList());
    if (!mounted) return;
    setState(() {
      _busyMatrix = false;
      if (ok) {
        _editingRoleId = null;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Permissions du rôle enregistrées'
          : 'Erreur lors de l\'enregistrement des permissions'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  /// ⭐ Initialise les rôles et permissions plateforme/école
  ///    (POST /settings/rbac/ensure-initialized — bouton web « Initialiser »).
  Future<void> _initializeRbac() async {
    if (_busyInit) return;
    setState(() => _busyInit = true);
    final bool ok = await _repo!.ensureRbacInitialized();
    if (!mounted) return;
    setState(() => _busyInit = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Rôles et permissions initialisés et enregistrés en BDD'
          : 'Impossible d\'initialiser les rôles (vérifiez l\'API)'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _createRole() async {
    if (_newRoleName.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Le nom du rôle est requis'),
        backgroundColor: HelmPalette.amber,
      ));
      return;
    }
    setState(() => _saving = true);
    final Map<String, dynamic>? created = await _repo!.createRole(
        <String, dynamic>{
      'name': _newRoleName.text.trim().toUpperCase().replaceAll(' ', '_'),
      'displayName': _newRoleName.text.trim(),
      'description': _newRoleDescription.text.trim(),
    });
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (created != null) {
        _newRoleName.clear();
        _newRoleDescription.clear();
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(created != null ? 'Rôle créé' : 'Erreur lors de la création du rôle'),
      backgroundColor:
          created != null ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _assignRole(String userId, String roleId) async {
    setState(() => _saving = true);
    final bool ok = await _repo!.assignRole(userId, roleId);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Rôle attribué' : 'Erreur lors de l\u2019attribution'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    _pendingRoleIds.clear();
    _editingUserId = null;
    await _load();
  }

  Future<void> _revokeRole(String userId, String roleId) async {
    setState(() => _saving = true);
    final bool ok = await _repo!.revokeRole(userId, roleId);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Rôle révoqué' : 'Erreur lors de la révocation'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 260, radius: 16)],
      );
    }
    return _TabScaffold(
      onRefresh: _load,
      children: <Widget>[
        const SettingsNotice(
          text:
              'Contrôle d\u2019accès multi-tenant : rôles plateforme et rôles '
              'école, permissions par module et action. Attribution multi-rôles '
              'possible (ex : Enseignant + Directeur) — les accès sont cumulés.',
        ),
        const SizedBox(height: 12),

        // ── Sous-onglets ──
        Row(
          children: <Widget>[
            _SubTabChip(
              label: 'Rôles & Permissions',
              icon: Icons.manage_accounts_outlined,
              active: _subTab == 'roles',
              onTap: () => setState(() => _subTab = 'roles'),
            ),
            const SizedBox(width: 8),
            _SubTabChip(
              label: 'Liste des utilisateurs',
              icon: Icons.groups_outlined,
              active: _subTab == 'users',
              onTap: () => setState(() => _subTab = 'users'),
            ),
          ],
        ),
        const SizedBox(height: 12),

        if (_subTab == 'roles') ...<Widget>[
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Rôles de l\u2019établissement'),
                // ⭐ Initialiser (miroir web — visible si liste vide OU toujours
                //    accessible pour compléter la matrice de permissions).
                Align(
                  alignment: Alignment.centerRight,
                  child: PedaButton(
                    label: _busyInit ? 'Initialisation…' : 'Initialiser les rôles et permissions',
                    icon: Icons.build_circle_outlined,
                    onPressed: _busyInit ? null : _initializeRbac,
                  ),
                ),
                const SizedBox(height: 8),
                if (_roles.isEmpty)
                  const EmptyState(
                      message: 'Aucun rôle — utilisez « Initialiser » ou créez le premier rôle ci-dessous.',
                      icon: Icons.badge_outlined)
                else
                  ..._roles.map((Map<String, dynamic> r) {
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
                          const Icon(Icons.badge_outlined,
                              size: 16, color: HelmPalette.navy700),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  _roleDisplayName(r),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.graphite900,
                                  ),
                                ),
                                if (r['description'] != null)
                                  Text(
                                    '${r['description']}',
                                    style: const TextStyle(
                                        fontSize: 10,
                                        color: HelmPalette.graphite500),
                                  ),
                              ],
                            ),
                          ),
                          if (r['isSystem'] == true)
                            const StatusBadge(
                                label: 'Système',
                                bg: Color(0xFFEFF6FF),
                                fg: HelmPalette.navy700),
                          // ⭐ 2026-12-18 — ouvrir la matrice des permissions
                          InkWell(
                            onTap: () => _openPermissionMatrix(r),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 5),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFBFDBFE)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: const <Widget>[
                                  Icon(Icons.key_outlined,
                                      size: 12, color: Color(0xFF1D4ED8)),
                                  SizedBox(width: 4),
                                  Text('Permissions',
                                      style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF1D4ED8))),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                const SizedBox(height: 8),
                _FieldCompact(
                    label: 'Nouveau rôle *',
                    controller: _newRoleName,
                    hint: 'Ex : Surveillant Général'),
                _FieldCompact(
                    label: 'Description',
                    controller: _newRoleDescription),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: HelmPalette.navySite),
                  onPressed: _saving ? null : _createRole,
                  icon: _saving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.add, size: 16),
                  label: const Text('Créer le rôle',
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        ] else ...<Widget>[
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Utilisateurs du tenant'),
                // ⭐ MATRICE DES PERMISSIONS (édition inline — miroir web).
                if (_editingRoleId != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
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
                            Expanded(
                              child: Text(
                                'Permissions du rôle — ${_roleDisplayName(_roles.firstWhere((Map<String, dynamic> r) => '${r['id']}' == _editingRoleId, orElse: () => <String, dynamic>{}))}',
                                style: const TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w900, color: HelmPalette.graphite900),
                              ),
                            ),
                            InkWell(
                              onTap: () => setState(() => _editingRoleId = null),
                              child: const Icon(Icons.close, size: 16, color: HelmPalette.graphite500),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (_permissions.isEmpty)
                          const Text(
                            'Aucune permission. Utilisez le bouton « Initialiser les rôles et permissions ».',
                            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                          )
                        else
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 320),
                            child: SingleChildScrollView(
                              child: Column(
                                children: <Widget>[
                                  for (final Map<String, dynamic> perm in _permissions)
                                    CheckboxListTile(
                                      dense: true,
                                      visualDensity: VisualDensity.compact,
                                      controlAffinity: ListTileControlAffinity.leading,
                                      title: Text(
                                        '${perm['description'] ?? perm['label'] ?? perm['code'] ?? ''}',
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                      subtitle: Text('${perm['code'] ?? perm['id'] ?? ''}',
                                          style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500)),
                                      value: _pendingPermissionIds
                                          .contains('${perm['id'] ?? perm['code'] ?? ''}'),
                                      onChanged: (bool? v) {
                                        setState(() {
                                          final String key =
                                              '${perm['id'] ?? perm['code'] ?? ''}';
                                          if (v == true) {
                                            _pendingPermissionIds.add(key);
                                          } else {
                                            _pendingPermissionIds.remove(key);
                                          }
                                        });
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                        if (_permissions.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 8),
                          PedaButton(
                            label: _busyMatrix ? 'Enregistrement…' : 'Enregistrer les permissions',
                            icon: Icons.save_outlined,
                            onPressed: _busyMatrix ? null : _savePermissionMatrix,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (_users.isEmpty)
                  const EmptyState(
                      message:
                          'Aucun utilisateur dans cet établissement.',
                      icon: Icons.groups_outlined)
                else
                  ..._users.map((Map<String, dynamic> u) {
                    final String userId = '${u['id'] ?? ''}';
                    final List<String> assigned = _userRoleIds(u);
                    final bool editing = _editingUserId == userId;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: HelmPalette.cloud,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: editing
                              ? HelmPalette.navySite.withValues(alpha: 0.5)
                              : HelmPalette.borderLight,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              CircleAvatar(
                                radius: 13,
                                backgroundColor: const Color(0xFFEFF6FF),
                                child: Text(
                                  '${u['firstName'] ?? ''}'
                                          .isNotEmpty
                                      ? '${u['firstName'] ?? ''}'[0].toUpperCase()
                                      : '?',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                    color: HelmPalette.navy700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      '${u['firstName'] ?? ''} ${u['lastName'] ?? ''}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: HelmPalette.graphite900,
                                      ),
                                    ),
                                    Text(
                                      '${u['email'] ?? ''}',
                                      style: const TextStyle(
                                          fontSize: 10,
                                          color: HelmPalette.graphite500),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 5,
                            runSpacing: 5,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              if (assigned.isEmpty && !editing)
                                const Text(
                                  'Aucun rôle',
                                  style: TextStyle(
                                      fontSize: 10.5,
                                      fontStyle: FontStyle.italic,
                                      color: HelmPalette.graphite500),
                                ),
                              for (final Map<String, dynamic> r in _roles
                                  .where((Map<String, dynamic> r) =>
                                      assigned.contains('${r['id'] ?? ''}')))
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                        color: const Color(0xFFBFDBFE)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Text(
                                        _roleDisplayName(r),
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: HelmPalette.navy800,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      GestureDetector(
                                        onTap: _saving
                                            ? null
                                            : () => _revokeRole(
                                                userId, '${r['id'] ?? ''}'),
                                        child: const Icon(Icons.close,
                                            size: 11,
                                            color: HelmPalette.crimson500),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          if (editing) ...<Widget>[
                            const Text(
                              'Cocher les rôles à attribuer :',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite700),
                            ),
                            const SizedBox(height: 4),
                            ..._roles
                                .where((Map<String, dynamic> r) =>
                                    !assigned
                                        .contains('${r['id'] ?? ''}'))
                                .map((Map<String, dynamic> r) {
                              final String rid = '${r['id'] ?? ''}';
                              return InkWell(
                                onTap: () => setState(() {
                                  if (_pendingRoleIds.contains(rid)) {
                                    _pendingRoleIds.remove(rid);
                                  } else {
                                    _pendingRoleIds.add(rid);
                                  }
                                }),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 3),
                                  child: Row(
                                    children: <Widget>[
                                      Checkbox(
                                        value:
                                            _pendingRoleIds.contains(rid),
                                        activeColor: HelmPalette.navySite,
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        onChanged: (bool? v) =>
                                            setState(() {
                                          if (v == true) {
                                            _pendingRoleIds.add(rid);
                                          } else {
                                            _pendingRoleIds.remove(rid);
                                          }
                                        }),
                                      ),
                                      Expanded(
                                        child: Text(
                                          _roleDisplayName(r),
                                          style: const TextStyle(
                                              fontSize: 11.5,
                                              color:
                                                  HelmPalette.graphite700),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                            Row(
                              children: <Widget>[
                                TextButton(
                                  onPressed: _saving
                                      ? null
                                      : () => setState(() {
                                            _editingUserId = null;
                                            _pendingRoleIds.clear();
                                          }),
                                  child: const Text('Annuler',
                                      style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: HelmPalette.graphite500)),
                                ),
                                const Spacer(),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                      backgroundColor:
                                          HelmPalette.navySite),
                                  onPressed: _saving ||
                                          _pendingRoleIds.isEmpty
                                      ? null
                                      : () async {
                                          for (final String rid
                                              in _pendingRoleIds) {
                                            await _assignRole(userId, rid);
                                          }
                                        },
                                  child: const Text('Attribuer',
                                      style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800)),
                                ),
                              ],
                            ),
                          ] else
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () => setState(() {
                                  _editingUserId = userId;
                                  _pendingRoleIds.clear();
                                }),
                                icon: const Icon(Icons.add_moderator_outlined,
                                    size: 15),
                                label: const Text('Attribuer des rôles',
                                    style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700)),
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
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 12 — SÉCURITÉ (politique mots de passe, 2FA, sessions)
// ═══════════════════════════════════════════════════════════════════════════

class SettingsSecurityTab extends ConsumerStatefulWidget {
  const SettingsSecurityTab({super.key});

  @override
  ConsumerState<SettingsSecurityTab> createState() =>
      _SettingsSecurityTabState();
}

class _SettingsSecurityTabState extends ConsumerState<SettingsSecurityTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  num _passwordMinLength = 8;
  bool _requireUppercase = true;
  bool _requireLowercase = true;
  bool _requireNumbers = true;
  bool _requireSpecial = false;
  bool _twoFactorEnabled = false;
  bool _requireEmailVerification = true;
  bool _notifyOnNewDevice = true;
  bool _deviceFingerprintEnabled = true;
  num _sessionTimeoutMinutes = 30;
  num _maxLoginAttempts = 5;
  num _lockoutDurationMinutes = 15;
  // ⭐ 2026-12-18 — parité web onglet Sécurité : conformité RGPD + accès
  //    inspection académique (lecture seule inspecteurs).
  bool _gdprCompliant = false;
  bool _allowInspectionAccess = false;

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
      final Map<String, dynamic>? s = await _repo!.security();
      if (!mounted) return;
      if (s != null) {
        _passwordMinLength = s['passwordMinLength'] is num ? s['passwordMinLength'] as num : 8;
        _requireUppercase = s['passwordRequireUppercase'] != false;
        _requireLowercase = s['passwordRequireLowercase'] != false;
        _requireNumbers = s['passwordRequireNumbers'] != false;
        _requireSpecial = s['passwordRequireSpecial'] == true;
        _twoFactorEnabled = s['twoFactorEnabled'] == true;
        _requireEmailVerification = s['requireEmailVerification'] != false;
        _notifyOnNewDevice = s['notifyOnNewDevice'] != false;
        _deviceFingerprintEnabled = s['deviceFingerprintEnabled'] != false;
        _sessionTimeoutMinutes =
            s['sessionTimeoutMinutes'] is num ? s['sessionTimeoutMinutes'] as num : 30;
        _maxLoginAttempts = s['maxLoginAttempts'] is num ? s['maxLoginAttempts'] as num : 5;
        _lockoutDurationMinutes = s['lockoutDurationMinutes'] is num
            ? s['lockoutDurationMinutes'] as num
            : 15;
        _gdprCompliant = s['gdprCompliant'] == true;
        _allowInspectionAccess = s['allowInspectionAccess'] == true;
      }
      setState(() {
        _loading = false;
        if (s == null) {
          _error = 'Paramètres de sécurité indisponibles.';
        }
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

  Future<void> _save() async {
    setState(() => _saving = true);
    final bool ok = await _repo!.saveSecurity(<String, dynamic>{
      'passwordMinLength': _passwordMinLength,
      'passwordRequireUppercase': _requireUppercase,
      'passwordRequireLowercase': _requireLowercase,
      'passwordRequireNumbers': _requireNumbers,
      'passwordRequireSpecial': _requireSpecial,
      'twoFactorEnabled': _twoFactorEnabled,
      'requireEmailVerification': _requireEmailVerification,
      'notifyOnNewDevice': _notifyOnNewDevice,
      'deviceFingerprintEnabled': _deviceFingerprintEnabled,
      'sessionTimeoutMinutes': _sessionTimeoutMinutes,
      'maxLoginAttempts': _maxLoginAttempts,
      'lockoutDurationMinutes': _lockoutDurationMinutes,
      'gdprCompliant': _gdprCompliant,
      'allowInspectionAccess': _allowInspectionAccess,
    });
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Paramètres de sécurité enregistrés'
          : 'Erreur lors de la sauvegarde'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 300, radius: 16)],
      );
    }
    return _TabScaffold(
      onRefresh: _load,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Politique de mots de passe'),
              _ToggleRow(
                  label: 'Exiger une majuscule',
                  value: _requireUppercase,
                  onChanged: (bool v) => setState(() => _requireUppercase = v)),
              _ToggleRow(
                  label: 'Exiger une minuscule',
                  value: _requireLowercase,
                  onChanged: (bool v) => setState(() => _requireLowercase = v)),
              _ToggleRow(
                  label: 'Exiger un chiffre',
                  value: _requireNumbers,
                  onChanged: (bool v) => setState(() => _requireNumbers = v)),
              _ToggleRow(
                  label: 'Exiger un caractère spécial',
                  value: _requireSpecial,
                  onChanged: (bool v) => setState(() => _requireSpecial = v)),
              _NumRow(
                  label: 'Longueur minimale',
                  value: _passwordMinLength,
                  onChanged: (num v) => _passwordMinLength = v),
            ],
          ),
        ),
        const SizedBox(height: 12),
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Sessions & Authentification'),
              _ToggleRow(
                  label: 'Double authentification (2FA)',
                  value: _twoFactorEnabled,
                  onChanged: (bool v) => setState(() => _twoFactorEnabled = v)),
              _ToggleRow(
                  label: 'Vérification e-mail requise',
                  value: _requireEmailVerification,
                  onChanged: (bool v) =>
                      setState(() => _requireEmailVerification = v)),
              _ToggleRow(
                  label: 'Notifier à la connexion d\u2019un nouvel appareil',
                  value: _notifyOnNewDevice,
                  onChanged: (bool v) => setState(() => _notifyOnNewDevice = v)),
              _ToggleRow(
                  label: 'Empreinte de l\u2019appareil (fingerprint)',
                  value: _deviceFingerprintEnabled,
                  onChanged: (bool v) =>
                      setState(() => _deviceFingerprintEnabled = v)),
              _NumRow(
                  label: 'Expiration de session (minutes)',
                  value: _sessionTimeoutMinutes,
                  onChanged: (num v) => _sessionTimeoutMinutes = v),
              _NumRow(
                  label: 'Tentatives de connexion max.',
                  value: _maxLoginAttempts,
                  onChanged: (num v) => _maxLoginAttempts = v),
              _NumRow(
                  label: 'Durée de verrouillage (minutes)',
                  value: _lockoutDurationMinutes,
                  onChanged: (num v) => _lockoutDurationMinutes = v),
              const SizedBox(height: 6),
              SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Conformité RGPD',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                      subtitle: const Text(
                          'Fonctionnalités de conformité au Règlement Général sur la Protection des Données',
                          style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500)),
                      value: _gdprCompliant,
                      activeColor: HelmPalette.navySite,
                      onChanged: (bool v) => setState(() => _gdprCompliant = v),
                    ),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Accès inspection académique',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                      subtitle: const Text(
                          'Autoriser l\'accès en lecture seule aux inspecteurs de l\'académie',
                          style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500)),
                      value: _allowInspectionAccess,
                      activeColor: HelmPalette.navySite,
                      onChanged: (bool v) => setState(() => _allowInspectionAccess = v),
                    ),
                    FilledButton.icon(
                style:
                    FilledButton.styleFrom(backgroundColor: HelmPalette.navySite),
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined, size: 16),
                label: const Text('Enregistrer',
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

// ═══════════════════════════════════════════════════════════════════════════
// ONGLET 13 — APPAREILS AUTORISÉS (connectés + historique de connexions)
// ═══════════════════════════════════════════════════════════════════════════

class SettingsDevicesTab extends ConsumerStatefulWidget {
  const SettingsDevicesTab({super.key});

  @override
  ConsumerState<SettingsDevicesTab> createState() => _SettingsDevicesTabState();
}

class _SettingsDevicesTabState extends ConsumerState<SettingsDevicesTab> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _subTab = 'connected'; // connected | history

  List<Map<String, dynamic>> _devices = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _history = const <Map<String, dynamic>>[];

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
      final List<Map<String, dynamic>> devices =
          await _repo!.connectedDevices();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _loading = false;
      });
      if (_subTab == 'history') {
        final List<Map<String, dynamic>> history = await _repo!.loginHistory();
        if (!mounted) return;
        setState(() => _history = history);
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

  Future<void> _loadHistory() async {
    setState(() => _loading = true);
    final List<Map<String, dynamic>> history = await _repo!.loginHistory();
    if (!mounted) return;
    setState(() {
      _history = history;
      _loading = false;
    });
  }

  Future<void> _approve(String deviceId) async {
    setState(() => _saving = true);
    final bool ok = await _repo!.approveDevice(deviceId);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Appareil approuvé — marqué comme trusted'
          : 'Erreur lors de l\u2019approbation'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _revoke(String deviceId) async {
    setState(() => _saving = true);
    final bool ok = await _repo!.revokeDevice(deviceId);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Appareil révoqué — il devra être revalidé'
          : 'Erreur lors de la révocation'),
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
    return _TabScaffold(
      onRefresh: _subTab == 'connected' ? _load : _loadHistory,
      children: <Widget>[
        Row(
          children: <Widget>[
            _SubTabChip(
              label: 'Connectés',
              icon: Icons.smartphone_outlined,
              active: _subTab == 'connected',
              onTap: () {
                setState(() => _subTab = 'connected');
                _load();
              },
            ),
            const SizedBox(width: 8),
            _SubTabChip(
              label: 'Historique',
              icon: Icons.history_outlined,
              active: _subTab == 'history',
              onTap: () {
                setState(() => _subTab = 'history');
                _loadHistory();
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_subTab == 'connected')
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Appareils connectés (30 jours)'),
                if (_devices.isEmpty)
                  const EmptyState(
                      message: 'Aucun appareil connecté récemment.',
                      icon: Icons.smartphone_outlined)
                else
                  ..._devices.map((Map<String, dynamic> d) {
                    final String id = '${d['id'] ?? d['deviceId'] ?? ''}';
                    final bool trusted = d['isTrusted'] == true;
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
                              const Icon(Icons.devices_other_outlined,
                                  size: 16, color: HelmPalette.navy700),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${d['deviceName'] ?? d['userAgent'] ?? 'Appareil'}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.graphite900,
                                  ),
                                ),
                              ),
                              StatusBadge(
                                label: trusted ? 'Trusted' : 'En attente',
                                bg: trusted
                                    ? const Color(0xFFDCFCE7)
                                    : const Color(0xFFFEF3C7),
                                fg: trusted
                                    ? const Color(0xFF166534)
                                    : const Color(0xFF92400E),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${d['userName'] ?? d['email'] ?? '—'}'
                            ' · ${d['ipAddress'] ?? d['ip'] ?? '—'}'
                            ' · ${'${d['lastSeenAt'] ?? d['lastActiveAt'] ?? d['createdAt'] ?? ''}'.split('T').first}',
                            style: const TextStyle(
                                fontSize: 10, color: HelmPalette.graphite500),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: <Widget>[
                              if (!trusted)
                                _MiniBtn(
                                  label: 'Approuver',
                                  icon: Icons.check_circle_outline,
                                  onTap: () => _approve(id),
                                ),
                              const SizedBox(width: 6),
                              _MiniBtn(
                                label: 'Révoquer',
                                icon: Icons.delete_outline,
                                danger: true,
                                onTap: () => _revoke(id),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          )
        else
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Historique des connexions'),
                if (_history.isEmpty)
                  const EmptyState(
                      message: 'Aucune connexion enregistrée.',
                      icon: Icons.history_outlined)
                else
                  ..._history.map((Map<String, dynamic> h) {
                    final bool success =
                        h['success'] != false && h['status'] != 'FAILED';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: HelmPalette.cloud,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: HelmPalette.borderLight),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            success
                                ? Icons.check_circle_outline
                                : Icons.block_outlined,
                            size: 15,
                            color: success
                                ? HelmPalette.emeraldDeep
                                : HelmPalette.crimson500,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  '${h['userName'] ?? h['email'] ?? 'Utilisateur'}'
                                  ' · ${h['deviceName'] ?? h['userAgent'] ?? '—'}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.graphite900,
                                  ),
                                ),
                                Text(
                                  '${h['ipAddress'] ?? h['ip'] ?? '—'}'
                                  ' · ${'${h['createdAt'] ?? h['timestamp'] ?? ''}'.replaceAll('T', ' ').split('.').first}',
                                  style: const TextStyle(
                                      fontSize: 10,
                                      color: HelmPalette.graphite500),
                                ),
                              ],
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

// ═══════════════════════════════════════════════════════════════════════════
// Widgets locaux partagés (accès).
// ═══════════════════════════════════════════════════════════════════════════

/// Squelette commun des onglets access (ListView aérée + responsive).
class _TabScaffold extends StatelessWidget {
  const _TabScaffold({required this.children, this.onRefresh});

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

class _SubTabChip extends StatelessWidget {
  const _SubTabChip({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? HelmPalette.navySite : Colors.white,
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(17),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
            border: Border.all(
              color: active
                  ? HelmPalette.navySite
                  : HelmPalette.navySite.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon,
                  size: 13,
                  color: active ? Colors.white : HelmPalette.graphite500),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? Colors.white : HelmPalette.graphite700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: HelmPalette.graphite700,
                height: 1.35,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Switch(value: value, activeColor: HelmPalette.navySite, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _NumRow extends StatefulWidget {
  const _NumRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final num value;
  final ValueChanged<num> onChanged;

  @override
  State<_NumRow> createState() => _NumRowState();
}

class _NumRowState extends State<_NumRow> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.value % 1 == 0
          ? widget.value.toInt().toString()
          : widget.value.toString());

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              widget.label,
              style: const TextStyle(
                  fontSize: 12, color: HelmPalette.graphite700),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 64,
            child: TextFormField(
              controller: _ctrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 12.5, fontWeight: FontWeight.w800),
              decoration: const InputDecoration(isDense: true),
              onChanged: (String v) {
                final num? parsed = num.tryParse(v.replaceAll(',', '.'));
                if (parsed != null) widget.onChanged(parsed);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldCompact extends StatelessWidget {
  const _FieldCompact({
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
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite700,
            ),
          ),
          const SizedBox(height: 4),
          TextFormField(
            controller: controller,
            style: const TextStyle(fontSize: 12.5),
            decoration: InputDecoration(hintText: hint, isDense: true),
          ),
        ],
      ),
    );
  }
}

class _MiniBtn extends StatelessWidget {
  const _MiniBtn({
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
        danger ? HelmPalette.crimson500 : HelmPalette.emeraldDeep;
    return Material(
      color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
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
