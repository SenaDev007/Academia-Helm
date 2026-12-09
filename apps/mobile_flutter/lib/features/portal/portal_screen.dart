import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'school_search_sheet.dart';

/// Types de portails — mêmes définitions que `PORTAL_DEFINITIONS` web
/// (la carte PLATFORM est volontairement absente, comme sur le site).
enum PortalType { school, teacher, parent, publicPortal }

extension PortalTypeX on PortalType {
  String get title {
    switch (this) {
      case PortalType.school:
        return 'École';
      case PortalType.teacher:
        return 'Enseignant';
      case PortalType.parent:
        return 'Parent / Élève';
      case PortalType.publicPortal:
        return 'Public';
    }
  }

  String get description {
    switch (this) {
      case PortalType.school:
        return 'Gestion de l\'établissement';
      case PortalType.teacher:
        return 'Pédagogie & suivi';
      case PortalType.parent:
        return 'Suivi & communication';
      case PortalType.publicPortal:
        return 'Pré-inscription & acquisition';
    }
  }

  String get subtitle {
    switch (this) {
      case PortalType.publicPortal:
        return 'Pré-inscription — aucune authentification requise';
      default:
        return 'Recherchez votre établissement pour continuer';
    }
  }

  /// Valeur `portal_type` attendue par l'API.
  String get apiValue {
    switch (this) {
      case PortalType.school:
        return 'SCHOOL';
      case PortalType.teacher:
        return 'TEACHER';
      case PortalType.parent:
        return 'PARENT';
      case PortalType.publicPortal:
        return 'SCHOOL';
    }
  }

  IconData get icon {
    switch (this) {
      case PortalType.school:
        return Icons.location_city;
      case PortalType.teacher:
        return Icons.school;
      case PortalType.parent:
        return Icons.groups;
      case PortalType.publicPortal:
        return Icons.public;
    }
  }
}

/// Page « Accéder à votre portail » — point d'entrée public.
/// Palette Helm exclusive : Navy #0B2F73, Blue #1D4FA5, Gold #F5B335.
class PortalEntry extends ConsumerWidget {
  const PortalEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const List<PortalType> portals = PortalType.values;
    final double topInset = MediaQuery.of(context).padding.top;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xFFF8FAFC), Colors.white, Color(0xFFEFF4FB)],
          ),
        ),
        child: Stack(
          children: <Widget>[
            // Blobs décoratifs d'arrière-plan (comme le web, opacité 0.3).
            Positioned(
              top: topInset + 40,
              left: -60,
              child: _Blob(220, HelmPalette.navySite.withValues(alpha: 0.12)),
            ),
            Positioned(
              bottom: 140,
              right: -50,
              child: _Blob(240, HelmPalette.goldSite.withValues(alpha: 0.10)),
            ),
            Positioned(
              top: MediaQuery.of(context).size.height * 0.45,
              left: MediaQuery.of(context).size.width * 0.3,
              child: _Blob(180, HelmPalette.blueSite.withValues(alpha: 0.10)),
            ),
            Column(
              children: <Widget>[
                // ── Header navy fixe (prolongé sous la barre d'état) ──
                Container(
                  height: 56 + topInset,
                  color: HelmPalette.navySite,
                  padding: EdgeInsets.fromLTRB(14, topInset, 14, 0),
                  child: Row(
                      children: <Widget>[
                        const HelmLogo(size: 38),
                        const SizedBox(width: 10),
                        const HelmWordmark(),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(Icons.shield_outlined,
                                  color: HelmPalette.goldSite, size: 15),
                              SizedBox(width: 6),
                              Text(
                                'Officiel',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  // ── Contenu ──
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          FadeSlideIn(
                            horizontalOffset: const Offset(-10, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Text(
                                  'Accéder à votre portail',
                                  style: TextStyle(
                                    fontSize: 22,
                                    height: 1.15,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.navySite,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  'Academia Helm — Plateforme de pilotage éducatif',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: HelmPalette.graphite500.withValues(alpha: 0.9),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                          ...List<Widget>.generate(portals.length, (int i) {
                            return FadeSlideIn(
                              delay: Duration(milliseconds: 80 + i * 60),
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _PortalCard(
                                  type: portals[i],
                                  onTap: () => _openSchoolSearch(context, portals[i]),
                                ),
                              ),
                            );
                          }),
                          const SizedBox(height: 6),
                          Center(
                            child: Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.8),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: HelmPalette.navySite.withValues(alpha: 0.08),
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(Icons.verified_user_outlined,
                                      color: HelmPalette.navySite, size: 15),
                                  SizedBox(width: 7),
                                  Text(
                                    'Portail officiel sécurisé Academia Helm',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: HelmPalette.graphite500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
      ),
    );
  }

  void _openSchoolSearch(BuildContext context, PortalType type) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SchoolSearchSheet(type: type),
    );
  }
}

class _Blob extends StatelessWidget {
  const _Blob(this.size, this.color);

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}

/// Carte portail — pastille dégradée + titre navy + flèche, léger
/// enfoncement au tap (équivalent des micro-interactions web).
class _PortalCard extends StatelessWidget {
  const _PortalCard({required this.type, required this.onTap});

  final PortalType type;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.12)),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: HelmPalette.navySite.withValues(alpha: 0.05),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Container(
            constraints: const BoxConstraints(minHeight: 68),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[Color(0x140B2F73), Color(0x0C1D4FA5)],
                    ),
                  ),
                  child: Icon(type.icon, color: HelmPalette.navySite, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        type.title,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.navySite,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        type.description,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.arrow_forward_ios,
                    size: 15, color: HelmPalette.borderInput),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
