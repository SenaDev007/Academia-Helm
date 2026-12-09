import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 10 « Documents » — miroir du web /app/parent/documents :
// le portail parent n'expose pas encore d'endpoint de documents ; côté web
// les cartes « Certificat de scolarité », « Attestation de paiement » et
// « Carnet de liaison » déclenchent un simple avertissement « prochainement »
// et le bulletin précise « disponible après les compositions ».
// Réplique fidèle SANS bouton mort : chaque carte informe explicitement que
// le document est généré par l'école (badge « À venir » / « Sur publication »),
// avec le rappel des enfants concernés.
// ═══════════════════════════════════════════════════════════════════════════

class ParentDocumentsScreen extends ConsumerStatefulWidget {
  const ParentDocumentsScreen({super.key});

  @override
  ConsumerState<ParentDocumentsScreen> createState() =>
      _ParentDocumentsScreenState();
}

class _ParentDocumentsScreenState extends ConsumerState<ParentDocumentsScreen> {
  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);
    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: <Widget>[
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                  ),
                  child: const Icon(Icons.folder_outlined,
                      size: 20, color: HelmPalette.emeraldDeep),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Documents',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        children.isEmpty
                            ? 'Aucun enfant lié à votre compte'
                            : 'Documents de ${(child['firstName'] ?? '').toString()} ${(child['lastName'] ?? '').toString()}',
                        style: TextStyle(
                          fontSize: 12,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ── Information sur la disponibilité ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 40),
            child: HelmCard(
              borderColor: HelmPalette.goldSite.withValues(alpha: 0.5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Icon(Icons.info_outline, size: 18, color: HelmPalette.goldText),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      "Les attestations et certificats sont générés par l'école. "
                      "Dès qu'un document officiel sera disponible pour vos enfants, "
                      "il apparaîtra ici prêt à être partagé.",
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: HelmPalette.graphite700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // ── Cartes documents ──
          for (int i = 0; i < _documents.length; i++)
            FadeSlideIn(
              delay: Duration(milliseconds: 80 + i * 40),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _docCard(_documents[i]),
              ),
            ),

          const SizedBox(height: 6),

          // ── Enfants concernés ──
          if (children.isNotEmpty) ...<Widget>[
            Text(
              'Vos enfants',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: HelmPalette.graphite700,
              ),
            ),
            const SizedBox(height: 10),
            for (int i = 0; i < children.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: 240 + i * 40),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: HelmCard(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 34,
                          height: 34,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: HelmPalette.navySite.withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            _initialsOf(children[i]),
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navySite,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${(children[i]['firstName'] ?? '').toString()} ${(children[i]['lastName'] ?? '').toString()}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.navy900,
                                ),
                              ),
                              Text(
                                '${(children[i]['className'] ?? 'Classe non assignée').toString()} · Matricule ${(children[i]['matricule'] ?? '—').toString()}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: HelmPalette.graphite500
                                      .withValues(alpha: 0.95),
                                ),
                              ),
                            ],
                          ),
                        ),
                        statusBadge('Dossier école', HelmPalette.graphite500,
                            fontSize: 9.5),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _docCard(_Doc d) {
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: d.color.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(HelmRadius.field),
                ),
                child: Icon(d.icon, size: 19, color: d.color),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      d.title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    Text(
                      d.subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ],
                ),
              ),
              statusBadge(d.badge, d.badgeColor, fontSize: 9.5),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            d.detail,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.4,
              color: HelmPalette.graphite700.withValues(alpha: 0.9),
            ),
          ),
        ],
      ),
    );
  }
}

String _initialsOf(Map<String, dynamic> c) {
  final String fn = (c['firstName'] ?? '').toString();
  final String ln = (c['lastName'] ?? '').toString();
  final String r = ((fn.isNotEmpty ? fn[0] : '') + (ln.isNotEmpty ? ln[0] : '')).toUpperCase();
  return r.isEmpty ? '—' : r;
}

class _Doc {
  final String title;
  final String subtitle;
  final String detail;
  final IconData icon;
  final Color color;
  final String badge;
  final Color badgeColor;

  const _Doc({
    required this.title,
    required this.subtitle,
    required this.detail,
    required this.icon,
    required this.color,
    required this.badge,
    required this.badgeColor,
  });
}

const List<_Doc> _documents = <_Doc>[
  _Doc(
    title: 'Certificat de scolarité',
    subtitle: "Atteste que l'élève est inscrit",
    detail:
        "Délivré par le secrétariat de l'école. Demandez-le auprès de l'administration "
        "— il sera téléchargeable depuis ce portail dès l'activation par l'école.",
    icon: Icons.file_present_outlined,
    color: HelmPalette.navySite,
    badge: 'À venir',
    badgeColor: HelmPalette.goldText,
  ),
  _Doc(
    title: 'Attestation de paiement',
    subtitle: 'Récapitulatif des paiements',
    detail:
        "Générée par le service comptable après versement. En attendant, l'historique "
        "complet des versements et les reçus sont consultables dans le module Paiements.",
    icon: Icons.receipt_long_outlined,
    color: HelmPalette.emeraldDeep,
    badge: 'À venir',
    badgeColor: HelmPalette.goldText,
  ),
  _Doc(
    title: 'Bulletin de notes',
    subtitle: 'Dernier bulletin disponible',
    detail:
        "Disponible après les compositions — consultable et partageable directement "
        "dans le module Notes et Bulletins dès sa publication par l'école.",
    icon: Icons.description_outlined,
    color: HelmPalette.navy700,
    badge: 'Sur publication',
    badgeColor: HelmPalette.navySite,
  ),
  _Doc(
    title: 'Carnet de liaison',
    subtitle: "Messages de l'école",
    detail:
        "La communication avec l'école passe par le module Messages (Helm Connect) ; "
        "la version carnet papier numérique sera proposée prochainement.",
    icon: Icons.menu_book_outlined,
    color: HelmPalette.amber,
    badge: 'À venir',
    badgeColor: HelmPalette.goldText,
  ),
];
