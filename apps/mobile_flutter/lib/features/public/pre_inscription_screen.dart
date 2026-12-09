import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/storage/session_store.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';

/// Pré-inscription publique (portail PUBLIC) — le flux complet
/// d'acquisition reste sur le site web ; cette page mobile donne
/// l'accès au lien exact de l'école choisie.
class PreInscriptionScreen extends ConsumerStatefulWidget {
  const PreInscriptionScreen({super.key});

  @override
  ConsumerState<PreInscriptionScreen> createState() => _PreInscriptionScreenState();
}

class _PreInscriptionScreenState extends ConsumerState<PreInscriptionScreen> {
  String? _schoolName;
  String? _slug;

  @override
  void initState() {
    super.initState();
    _loadSchool();
  }

  Future<void> _loadSchool() async {
    final PublicSchool? school =
        await ref.read(sessionStoreProvider).readSelectedSchool();
    if (!mounted) return;
    setState(() {
      _schoolName = school?.name;
      _slug = school?.slug;
    });
  }

  @override
  Widget build(BuildContext context) {
    final String url = _slug == null || _slug!.isEmpty
        ? 'https://academiahelm.com/public/pre-enrollment'
        : 'https://academiahelm.com/public/pre-enrollment?school=$_slug';

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: HelmPalette.loginBackdrop),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                IconButton(
                  onPressed: () => context.go('/portal'),
                  icon: const Icon(Icons.arrow_back, size: 20),
                  color: HelmPalette.graphite700,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Pré-inscription',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _schoolName == null
                      ? 'Public — aucune authentification requise'
                      : _schoolName!,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: HelmPalette.graphite500.withValues(alpha: 0.95),
                  ),
                ),
                const SizedBox(height: 18),
                FadeSlideIn(
                  child: HelmCard(
                    child: Column(
                      children: <Widget>[
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(13),
                            gradient: HelmPalette.brandGradient,
                          ),
                          child: const Icon(Icons.public,
                              color: Colors.white, size: 24),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Formulaire de pré-inscription en ligne',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Le parcours complet d\'acquisition (dossier, documents, '
                          'paiement des frais de dossier) reste disponible sur le '
                          'site web officiel d\'Academia Helm.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.5,
                            color: HelmPalette.graphite500.withValues(alpha: 0.95),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: HelmPalette.mist,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            url,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: HelmPalette.navy700,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        GradientButton(
                          label: 'Retour au portail',
                          icon: Icons.arrow_back,
                          onPressed: () => context.go('/portal'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
