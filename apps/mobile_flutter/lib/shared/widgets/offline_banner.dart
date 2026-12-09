import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/offline/network_service.dart';
import '../../core/offline/offline_controller.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// OFFLINE BANNER — bandeau de statut offline-first, miroir des composants
// web `OfflineIndicator` + `SyncStatusBadge` + `SyncToast` :
//   • bandeau ambre « Mode hors ligne » quand la connexion est perdue ;
//   • bandeau navy « N modifications en attente » avec bouton Synchroniser
//     (spinner pendant l'envoi) ;
//   • apparition/disparition animées (AnimatedSize + fondu/glissement).
// ═══════════════════════════════════════════════════════════════════════════

class OfflineBanner extends ConsumerWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final OfflineState offline = ref.watch(offlineControllerProvider);
    final bool showOffline = offline.status == NetworkStatus.offline;
    final bool showPending = offline.pendingCount > 0;
    final bool visible = showOffline || showPending;

    return AnimatedSize(
      duration: HelmMotion.fast,
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: visible
          ? TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: 1),
              duration: HelmMotion.normal,
              curve: Curves.easeOut,
              builder: (BuildContext context, double t, Widget? child) {
                return Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(0, (1 - t) * -8),
                    child: child,
                  ),
                );
              },
              child: _BannerContent(
                key: ValueKey<String>('offline-${showOffline ? 'off' : 'sync'}'),
                offline: offline,
                showOffline: showOffline,
              ),
            )
          : const SizedBox(width: double.infinity),
    );
  }
}

class _BannerContent extends ConsumerWidget {
  const _BannerContent({super.key, required this.offline, required this.showOffline});

  final OfflineState offline;
  final bool showOffline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Color bg = showOffline ? HelmPalette.amber : HelmPalette.navy700;

    return Material(
      color: bg,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            children: <Widget>[
              Icon(
                showOffline
                    ? Icons.cloud_off_outlined
                    : (offline.syncing ? Icons.sync : Icons.cloud_upload_outlined),
                size: 16,
                color: Colors.white,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  showOffline
                      ? 'Mode hors ligne — les données proviennent du cache local. '
                          'Vos modifications seront envoyées automatiquement.'
                      : (offline.syncing
                          ? 'Synchronisation en cours…'
                          : '${offline.pendingCount} modification(s) en attente '
                              'de synchronisation'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                    height: 1.25,
                  ),
                ),
              ),
              if (!showOffline) ...<Widget>[
                const SizedBox(width: 8),
                if (offline.syncing)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                else
                  _SyncButton(
                    onTap: () =>
                        ref.read(offlineControllerProvider.notifier).syncNow(),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SyncButton extends StatelessWidget {
  const _SyncButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(HelmRadius.pill),
      child: InkWell(
        borderRadius: BorderRadius.circular(HelmRadius.pill),
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Text(
            'Synchroniser',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}
