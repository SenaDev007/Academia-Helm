import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'mypaie_repository.dart';
import '../../../core/auth/auth_controller.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Ma Paie — réplique de `MyPayslipsWorkspace.tsx` (web, self-service).
// Liste des fiches de paie / états de paiement émis par le RH (par période,
// net à payer) + PDF archivé scellé SHA-256 via lien copiable (pattern
// « Reçu PDF » de finance_tab_payments — aucune visionneuse mobile).
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, String> kPayslipTypeLabels = <String, String>{
  'FICHE_DE_PAIE': 'Fiche de paie',
  'ETAT_DE_PAIEMENT': 'État de paiement',
};

class MyPayslipsModuleScreen extends ConsumerStatefulWidget {
  const MyPayslipsModuleScreen({super.key});

  @override
  ConsumerState<MyPayslipsModuleScreen> createState() =>
      _MyPayslipsModuleScreenState();
}

class _MyPayslipsModuleScreenState
    extends ConsumerState<MyPayslipsModuleScreen> {
  MyPayslipsRepository? _repo;
  bool _loading = true;
  String? _error;
  MyPayslipsPayload? _payload;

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
    _repo ??= MyPayslipsRepository(ref.read(apiClientProvider).dio);
    try {
      final MyPayslipsPayload? payload = await _repo!.load();
      if (!mounted) return;
      setState(() {
        _payload = payload;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Chargement impossible : $e';
        _loading = false;
      });
    }
  }

  void _openPdfLink(MyPayslipDoc doc) {
    final MyPayslipsRepository? repo = _repo;
    if (repo == null) return;
    final String url = repo.downloadUrl(doc.id);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'PDF — ${kPayslipTypeLabels[doc.documentType] ?? doc.documentType} '
              '${doc.periodLabel}',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Le PDF archivé (scellé SHA-256) s\'ouvre dans un navigateur '
              'connecté à la plateforme web. Copiez le lien ci-dessous puis '
              'collez-le dans votre navigateur.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: HelmPalette.graphite500,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Text(
                url,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: HelmPalette.graphite700,
                ),
              ),
            ),
            const SizedBox(height: 12),
            GradientButton(
              label: 'Copier le lien',
              icon: Icons.copy_outlined,
              height: 42,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: url));
                if (ctx.mounted) Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Lien copié — collez-le dans un navigateur '
                        'connecté à la plateforme web.',
                        style: TextStyle(fontSize: 12.5)),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final MyPayslipsPayload? payload = _payload;
    final List<MyPayslipDoc> docs =
        payload?.documents ?? const <MyPayslipDoc>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Ma Paie',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                payload?.staffName != null
                    ? '${payload!.staffName}'
                        '${payload.staffPosition != null ? ' — ${payload.staffPosition}' : ''}'
                        ' · ${docs.length} document(s)'
                    : 'Mes fiches de paie et états de paiement',
                style: const TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _loading
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: <Widget>[
                    for (int i = 0; i < 5; i++) ...<Widget>[
                      const ShimmerBox(
                          width: double.infinity, height: 70, radius: 12),
                      const SizedBox(height: 8),
                    ],
                  ],
                )
              : _error != null
                  ? ErrorPanel(message: _error!, onRetry: _load)
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: docs.isEmpty
                          ? ListView(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 0, 16, 24),
                              children: const <Widget>[
                                _EmptyCard(
                                  message:
                                      'Aucune fiche de paie ni état de '
                                      'paiement émis pour le moment. Vous '
                                      'serez notifié à chaque émission '
                                      'mensuelle.',
                                ),
                              ],
                            )
                          : ListView(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 0, 16, 24),
                              children: <Widget>[
                                ...docs.map((MyPayslipDoc d) => _PayslipCard(d, onDownload: _openPdfLink)),
                              ],
                            ),
                    ),
        ),
      ],
    );
  }
}

class _PayslipCard extends StatelessWidget {
  const _PayslipCard(this.doc, {this.onDownload});

  final MyPayslipDoc doc;
  final void Function(MyPayslipDoc)? onDownload;

  @override
  Widget build(BuildContext context) {
    final bool isEtat = doc.documentType == 'ETAT_DE_PAIEMENT';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: isEtat
                  ? const Color(0xFFEFF6FF)
                  : const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isEtat ? Icons.receipt_long_outlined : Icons.badge_outlined,
              size: 17,
              color: isEtat
                  ? HelmPalette.navy600
                  : const Color(0xFF059669),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  kPayslipTypeLabels[doc.documentType] ?? doc.documentType,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  [doc.periodLabel,
                   doc.documentNumber.isNotEmpty ? 'N° ${doc.documentNumber}' : null]
                      .whereType<String>()
                      .join(' • '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
                if (doc.statutContractuel != null)
                  Text(
                    'Statut : ${doc.statutContractuel}',
                    style: const TextStyle(
                        fontSize: 10, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                fmtFcfa(doc.net),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF059669),
                ),
              ),
              GestureDetector(
                onTap: onDownload != null
                    ? () => onDownload!(doc)
                    : null,
                child: Row(
                  children: <Widget>[
                    Icon(Icons.download_outlined,
                        size: 13,
                        color: onDownload != null
                            ? HelmPalette.navySite
                            : HelmPalette.graphite500),
                    const SizedBox(width: 3),
                    Text(
                      'PDF',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: onDownload != null
                            ? HelmPalette.navySite
                            : HelmPalette.graphite500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 11.5,
          color: HelmPalette.graphite500,
          height: 1.45,
        ),
      ),
    );
  }
}

/// Montant FCFA avec séparateurs — même format que le web (fr-FR).
String fmtFcfa(num? amount) {
  if (amount == null) return '—';
  final String s = amount.toInt().toString();
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    out.write(s[i]);
    final int remaining = s.length - 1 - i;
    if (remaining > 0 && remaining % 3 == 0) out.write(' ');
  }
  return '${out} FCFA';
}
