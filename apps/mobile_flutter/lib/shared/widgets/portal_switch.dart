import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/role_portal_map.dart';
import '../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ DOUBLE CASQUETTE (parité web `PortalSwitchButton`) — personnel
// administratif qui est AUSSI enseignant (secrétaire, comptable,
// secrétaire comptable…) : bascule du portail ÉCOLE vers le portail
// ENSEIGNANT et inversement, SANS déconnexion ni ressaisie d'identifiants.
//
// Miroir strict du comportement web :
//   • GET /portal/auth/switch-options au montage → le bouton ne s'affiche
//     QUE si le portail cible est éligible (`available`) ;
//   • POST /portal/auth/switch-portal { targetPortal } → nouveau JWT 24 h
//     + portalType — l'ancienne session reste valide (bascule réversible) ;
//   • redirection vers le shell du portail cible (le PORTAIL prévaut sur
//     le rôle de la base — `getEffectivePortal` web).
// ═══════════════════════════════════════════════════════════════════════════

class PortalSwitchTile extends ConsumerStatefulWidget {
  const PortalSwitchTile({
    super.key,
    required this.target,
    this.onSwitched,
  });

  /// Portail cible : `'TEACHER'` (depuis le shell école) ou `'SCHOOL'`
  /// (depuis le shell enseignant).
  final String target;

  /// Appelé après une bascule réussie (navigation vers le nouveau shell).
  final void Function()? onSwitched;

  @override
  ConsumerState<PortalSwitchTile> createState() => _PortalSwitchTileState();
}

class _PortalSwitchTileState extends ConsumerState<PortalSwitchTile> {
  bool _eligible = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadOptions());
  }

  Future<void> _loadOptions() async {
    final List<String> options =
        await ref.read(authControllerProvider.notifier).fetchSwitchOptions();
    if (!mounted) return;
    setState(() => _eligible = options.contains(widget.target.toUpperCase()));
  }

  bool get _toTeacher => widget.target.toUpperCase() == 'TEACHER';

  String get _label => _toTeacher
      ? "Basculer vers l'UI Enseignant"
      : "Basculer vers l'UI École";

  String get _sublabel => _toTeacher
      ? 'Vous avez aussi une casquette enseignant'
      : 'Vous avez aussi une casquette administrative';

  IconData get _icon => _toTeacher ? Icons.school_outlined : Icons.business_outlined;

  Future<void> _confirmAndSwitch() async {
    if (_busy) return;
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(_label, style: const TextStyle(fontSize: 17)),
        content: const Text(
          'Votre session reste active — aucune ressaisie '
          "d'identifiants. Vous pourrez rebasculer à tout moment.",
          style: TextStyle(fontSize: 13),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              'Basculer',
              style: TextStyle(color: HelmPalette.navy700),
            ),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;

    setState(() => _busy = true);
    final bool ok = await ref
        .read(authControllerProvider.notifier)
        .switchPortal(widget.target);
    if (!mounted) return;
    if (!ok) {
      setState(() => _busy = false);
      final String? err = ref.read(authControllerProvider).lastError;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(err ?? 'Bascule impossible. Veuillez réessayer.'),
        backgroundColor: HelmPalette.crimson600,
      ));
      return;
    }
    // Le tile vit dans un tiroir : on le referme avant de naviguer vers le
    // shell du portail cible (sinon le drawer reste empilé au-dessus).
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    widget.onSwitched?.call();
  }

  @override
  Widget build(BuildContext context) {
    // Miroir web : pas de flash de bouton — on ne rend RIEN tant que
    // l'éligibilité n'est pas confirmée par le serveur.
    if (!_eligible) return const SizedBox.shrink();
    return ListTile(
      leading: _busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            )
          : Icon(_icon, size: 20, color: HelmPalette.navy700),
      iconColor: HelmPalette.graphite700,
      title: Text(
        _label,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        _sublabel,
        style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
      ),
      onTap: _confirmAndSwitch,
    );
  }
}

/// Navigation post-bascule : le PORTAIL prévaut sur le rôle (miroir
/// `getEffectivePortal` web). À appeler depuis les shells après fermeture
/// du tiroir.
void goHomeForCurrentPortal(BuildContext context, WidgetRef ref) {
  final AuthState auth = ref.read(authControllerProvider);
  final int tenantCount = auth.availableTenants.length > 1 ? auth.availableTenants.length : 1;
  context.go(homeRouteForPortal(
    auth.portalType,
    auth.user?.role ?? '',
    tenantCount: tenantCount,
  ));
}
