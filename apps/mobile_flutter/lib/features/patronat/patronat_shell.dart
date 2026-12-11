import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'patronat_permissions.dart';
import 'patronat_repository.dart';
import 'sections/patronat_sec_pilotage.dart';
import 'sections/patronat_sec_gouvernance.dart';
import 'sections/patronat_sec_reseau.dart';
import 'sections/patronat_sec_examens.dart';
import 'sections/patronat_sec_notes.dart';
import 'sections/patronat_sec_analyse.dart';
import 'sections/patronat_sec_systeme.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Shell ACADÉMIA FEDERIS — transposition du `FederisLayout.tsx` web
// (parité 100 % web↔mobile).
//
//   - Header blanc OPAQUE avec ligne dorée en haut + bordure inférieure
//     (pattern PilotageTopBar), logo + nom du patronat, fonction du membre,
//     notifications, profil, déconnexion.
//   - Navigation 7 catégories (§7.1 cahier des charges) : PILOTAGE,
//     GOUVERNANCE, RÉSEAU, EXAMENS, RESSOURCES, ANALYSE, SYSTÈME — navy uni +
//     indicateur actif doré, filtrée par la FONCTION du membre
//     (canAccessPatronatRoute — miroir de canAccessRoute web).
//   - « Patronats territoriaux » : NATIONAL uniquement (orgLevel API).
//   - Bandeau d'abonnement si PENDING_PAYMENT / EXPIRED (§12.3).
//   - Fonction SAISIE_NOTES : UI dédiée « Saisie des notes » uniquement.
// ═══════════════════════════════════════════════════════════════════════════

/// Couleurs institutionnelles Federis (navy + or, comme la sidebar web).
const Color kFederisNavy900 = Color(0xFF172554); // blue-900
const Color kFederisNavy950 = Color(0xFF0C1229); // blue-950
const Color kFederisGold400 = Color(0xFFFACC15); // gold-400
const Color kFederisGold500 = Color(0xFFEAB308); // gold-500
const Color kFederisGold600 = Color(0xFFCA8A04); // gold-600

/// Entrée de navigation — même liste ordonnée que `federisNavItems`.
class _NavItem {
  final String id; // route canonique (/dashboard…)
  final String label;
  final IconData icon;
  final bool nationalOnly;
  const _NavItem(this.id, this.label, this.icon, {this.nationalOnly = false});
}

const List<(String, List<_NavItem>)> _kNavGroups = <(String, List<_NavItem>)>[
  (
    'PILOTAGE',
    <_NavItem>[_NavItem('/dashboard', 'Tableau de bord', Icons.dashboard)]
  ),
  (
    'GOUVERNANCE',
    <_NavItem>[
      _NavItem('/patronats', 'Patronats territoriaux', Icons.hub,
          nationalOnly: true),
      _NavItem('/bureau', 'Bureau & Membres', Icons.account_balance),
      _NavItem('/team', 'Équipe & Comptes', Icons.groups),
    ]
  ),
  (
    'RÉSEAU',
    <_NavItem>[_NavItem('/schools', 'Écoles rattachées', Icons.location_city)]
  ),
  (
    'EXAMENS',
    <_NavItem>[
      _NavItem('/subjects', 'Matières', Icons.menu_book),
      _NavItem('/exams', 'Examens nationaux', Icons.assignment),
      _NavItem('/centers', 'Centres, salles & Surveillants', Icons.class_),
      _NavItem('/candidates', 'Candidats', Icons.badge),
      _NavItem('/documents', 'Épreuves et documents', Icons.folder_shared),
      _NavItem('/grades', 'Notes et moyennes', Icons.grading),
      _NavItem('/saisie', 'Saisie des notes', Icons.edit_note),
      _NavItem('/deliberations', 'Délibération & relevés', Icons.fact_check),
    ]
  ),
  (
    'RESSOURCES',
    <_NavItem>[_NavItem('/question-bank', "Banque d'épreuves", Icons.local_library)]
  ),
  (
    'ANALYSE',
    <_NavItem>[
      _NavItem('/reports', 'Rapports et statistiques', Icons.query_stats),
      _NavItem('/archives', 'Archives', Icons.inventory_2),
    ]
  ),
  (
    'SYSTÈME',
    <_NavItem>[_NavItem('/settings', 'Paramètres', Icons.settings)]
  ),
];

class PatronatShell extends ConsumerStatefulWidget {
  const PatronatShell({super.key});

  @override
  ConsumerState<PatronatShell> createState() => _PatronatShellState();
}

class _PatronatShellState extends ConsumerState<PatronatShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  PatronatRepository? _repo;
  PatronatProfile? _profile;
  bool _loading = true;
  String _active = '/dashboard';

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    final PatronatProfile? p = await _repo!.profile();
    if (!mounted) return;
    setState(() {
      _profile = p;
      _loading = false;
      // Fonction SAISIE_NOTES : démarre directement sur son périmètre.
      final PatronatFunction fn = normalizePatronatRole(
          p?.userRole.isNotEmpty == true ? p!.userRole : _userRole);
      if (fn == PatronatFunction.saisieNotes) _active = '/saisie';
    });
  }

  String get _userRole {
    final String sessionRole =
        ref.read(authControllerProvider).user?.role ?? '';
    return _profile?.userRole.isNotEmpty == true
        ? _profile!.userRole
        : sessionRole;
  }

  List<_NavItem> get _visibleNav {
    final bool isNational = _profile?.isNational ?? false;
    final List<_NavItem> items = <_NavItem>[];
    for (final (String, List<_NavItem>) group in _kNavGroups) {
      for (final _NavItem item in group.$2) {
        if (item.nationalOnly && !isNational) continue;
        if (!canAccessPatronatRoute(_userRole, item.id)) continue;
        items.add(item);
      }
    }
    return items;
  }

  Future<void> _confirmLogout() async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Se déconnecter ?', style: TextStyle(fontSize: 17)),
        content: const Text(
            'Votre session locale sera purgée de cet appareil.',
            style: TextStyle(fontSize: 13)),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Déconnexion',
                style: TextStyle(color: HelmPalette.crimson600)),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      await ref.read(authControllerProvider.notifier).logout();
      if (mounted) context.go('/home');
    }
  }

  Widget _sectionFor(String id) {
    switch (id) {
      case '/dashboard':
        return const PatronatDashboardSection();
      case '/patronats':
        return const PatronatPatronatsSection();
      case '/bureau':
        return const PatronatBureauSection();
      case '/team':
        return const PatronatTeamSection();
      case '/schools':
        return const PatronatSchoolsSection();
      case '/subjects':
        return const PatronatSubjectsSection();
      case '/exams':
        return const PatronatExamsSection();
      case '/centers':
        return const PatronatCentersSection();
      case '/candidates':
        return const PatronatCandidatesSection();
      case '/documents':
        return const PatronatDocumentsSection();
      case '/grades':
        return const PatronatGradesSection();
      case '/saisie':
        return const PatronatSaisieSection();
      case '/deliberations':
        return const PatronatDeliberationsSection();
      case '/question-bank':
        return const PatronatQuestionBankSection();
      case '/reports':
        return const PatronatReportsSection();
      case '/archives':
        return const PatronatArchivesSection();
      case '/settings':
        return const PatronatSettingsSection();
      default:
        return const SizedBox.shrink();
    }
  }

  String _labelFor(String id) {
    for (final (String, List<_NavItem>) group in _kNavGroups) {
      for (final _NavItem item in group.$2) {
        if (item.id == id) return item.label;
      }
    }
    return 'Academia Federis';
  }

  @override
  Widget build(BuildContext context) {
    final AuthState auth = ref.watch(authControllerProvider);
    final String firstName = auth.user?.firstName ?? '';
    final String lastName = auth.user?.lastName ?? '';
    final String email = auth.user?.email ?? '';
    final String roleLabel = patronatRoleLabel(_userRole);
    final List<_NavItem> nav = _visibleNav;
    if (!nav.any((_NavItem n) => n.id == _active)) {
      _active = nav.isNotEmpty ? nav.first.id : '/dashboard';
    }
    final PatronatSubscription? sub = _profile?.subscription;
    final bool blocked = _profile?.subscriptionBlocked ?? false;
    final double topInset = MediaQuery.of(context).padding.top;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: const Color(0xFFF7F9FC),
      drawer: _buildDrawer(nav, email, roleLabel),
      body: Column(
        children: <Widget>[
          // ── HEADER — ligne dorée + barre blanche opaque (pattern web) ────
          Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
            ),
            padding: EdgeInsets.only(top: topInset),
            child: Column(
              children: <Widget>[
                // Ligne dorée institutionnelle
                Container(
                  height: 2,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: <Color>[kFederisNavy900, kFederisGold500, kFederisNavy900],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                  child: Row(
                    children: <Widget>[
                      IconButton(
                        icon: const Icon(Icons.menu, color: Color(0xFF374151)),
                        onPressed: () =>
                            _scaffoldKey.currentState?.openDrawer(),
                      ),
                      const SizedBox(width: 4),
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE5E7EB)),
                        ),
                        padding: const EdgeInsets.all(4),
                        child: const Icon(Icons.public,
                            color: kFederisNavy900, size: 22),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text('Academia Federis',
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: kFederisNavy900)),
                            Text(
                              _profile?.name ?? 'Espace patronat',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 10.5, color: Color(0xFF9CA3AF)),
                            ),
                          ],
                        ),
                      ),
                      // Fonction métier
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: kFederisNavy900.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(roleLabel,
                            style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: kFederisNavy900)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // ── Bandeau abonnement (§12.3) ───────────────────────────────────
          if (blocked && sub != null)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                border: Border.all(color: const Color(0xFFFDE68A)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.warning_amber_rounded,
                      color: Color(0xFFD97706), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      sub.status == 'EXPIRED'
                          ? 'Abonnement expiré — accès restreint'
                          : 'Activation requise — accès restreint',
                      style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF92400E)),
                    ),
                  ),
                ],
              ),
            ),
          // ── CONTENU ──────────────────────────────────────────────────────
          Expanded(
            child: _loading
                ? const Center(
                    child: SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(strokeWidth: 2.6)),
                  )
                : KeyedSubtree(
                    key: ValueKey<String>(_active),
                    child: _sectionFor(_active),
                  ),
          ),
        ],
      ),
    );
  }

  // ── Tiroir — navy uni + indicateur actif doré (pattern PilotageSidebar) ────
  Widget _buildDrawer(List<_NavItem> nav, String email, String roleLabel) {
    final AuthState auth = ref.read(authControllerProvider);
    final String fullName =
        ('${auth.user?.firstName ?? ''} ${auth.user?.lastName ?? ''}').trim();
    return Drawer(
      backgroundColor: kFederisNavy900,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(right: BorderSide(color: kFederisNavy950)),
        ),
        child: Column(
          children: <Widget>[
            Container(
              padding: EdgeInsets.only(
                  top: MediaQuery.of(context).padding.top + 12,
                  left: 16,
                  right: 16,
                  bottom: 12),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.all(5),
                    child: const Icon(Icons.public,
                        color: kFederisNavy900, size: 24),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('Academia Federis',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w800)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 4),
                children: <Widget>[
                  for (final (String, List<_NavItem>) group in _kNavGroups) ...<Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 10, 16, 6),
                      child: Text(
                        group.$1,
                        style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.4,
                            color: const Color(0xFF93C5FD).withValues(alpha: 0.8)),
                      ),
                    ),
                    for (final _NavItem item in group.$2)
                      if (!item.nationalOnly ||
                          _profile?.isNational == true)
                        if (canAccessPatronatRoute(_userRole, item.id))
                          _drawerTile(item, nav),
                  ],
                ],
              ),
            ),
            // Pied : utilisateur + déconnexion
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Colors.white10)),
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: <Color>[Color(0xFF1E40AF), kFederisNavy900],
                      ),
                      borderRadius: BorderRadius.all(Radius.circular(10)),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      fullName.isNotEmpty
                          ? fullName[0].toUpperCase()
                          : (email.isNotEmpty ? email[0].toUpperCase() : '?'),
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(fullName.isEmpty ? email : fullName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600)),
                        Text(roleLabel,
                            style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.55),
                                fontSize: 10)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Déconnexion sécurisée',
                    icon: const Icon(Icons.logout,
                        color: Color(0xFFF87171), size: 20),
                    onPressed: _confirmLogout,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _drawerTile(_NavItem item, List<_NavItem> nav) {
    final bool active = _active == item.id;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Material(
        color: active ? Colors.white.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            Navigator.of(context).pop();
            setState(() => _active = item.id);
          },
          child: Stack(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: <Widget>[
                    Icon(item.icon,
                        size: 19,
                        color: active
                            ? kFederisGold400
                            : const Color(0xFF93C5FD).withValues(alpha: 0.7)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            color: active
                                ? Colors.white
                                : const Color(0xFFBFDBFE).withValues(alpha: 0.85)),
                      ),
                    ),
                  ],
                ),
              ),
              if (active)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: Container(
                      width: 3,
                      height: 26,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[kFederisGold400, kFederisGold600],
                        ),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// En-tête de section standard (titre + sous-titre + action facultative) —
/// même sémantique que les pages web (h1 + paragraphe descriptif).
class PatronatSectionHeader extends StatelessWidget {
  const PatronatSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title,
                    style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF111827))),
                if (subtitle != null) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(subtitle!,
                      style: const TextStyle(
                          fontSize: 11.5, color: Color(0xFF6B7280))),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// KPI compact — même rendu que les cartes statistiques web.
class PatronatKpiCard extends StatelessWidget {
  const PatronatKpiCard({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.color = kFederisNavy900,
    this.suffix,
  });

  final String label;
  final String value;
  final IconData? icon;
  final Color color;
  final String? suffix;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (icon != null)
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 16, color: color),
            ),
          const Spacer(),
          Text('$value${suffix ?? ''}',
              style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: color)),
          const SizedBox(height: 2),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 10.5, color: Color(0xFF6B7280))),
        ],
      ),
    );
  }
}
