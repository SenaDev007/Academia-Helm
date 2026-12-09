import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'examreception_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Réception des épreuves — réplique de `ExamReceptionWorkspace.tsx` (web).
// Le secrétariat voit les blocs transmis par la direction
// (SENT_TO_SECRETARIAT = reçu), filtre par statut et récupère les PDF
// (bloc ou épreuve) via lien copiable — pattern établi de l'app mobile.
// ═══════════════════════════════════════════════════════════════════════════

/// Libellés statuts bloc — mapping exact du web (BLOCK_STATUS).
const Map<String, ({String label, Color bg, Color fg})> kBlockStatus =
    <String, ({String label, Color bg, Color fg})>{
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'SUBMITTED': (label: 'Transmis à la direction', bg: Color(0xFFEFF6FF), fg: HelmPalette.navy700),
  'VALIDATED': (label: 'Validé par la direction', bg: Color(0xFFECFDF5), fg: Color(0xFF059669)),
  'REJECTED': (label: 'Rejeté par la direction', bg: Color(0xFFFFF1F2), fg: Color(0xFFDC2626)),
  'SENT_TO_SECRETARIAT': (label: 'Envoyé au secrétariat', bg: Color(0xFFF5F3FF), fg: Color(0xFF6D28D9)),
};

class ExamReceptionModuleScreen extends ConsumerStatefulWidget {
  const ExamReceptionModuleScreen({super.key});

  @override
  ConsumerState<ExamReceptionModuleScreen> createState() =>
      _ExamReceptionModuleScreenState();
}

class _ExamReceptionModuleScreenState
    extends ConsumerState<ExamReceptionModuleScreen> {
  ExamReceptionRepository? _repo;
  bool _loading = true;
  ReceptionData? _data;
  String _filter = 'ALL';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final String? yearId =
        ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    _repo ??= ExamReceptionRepository(ref.read(apiClientProvider).dio);
    final ReceptionData data = await _repo!.load(yearId);
    if (!mounted) return;
    setState(() {
      _data = data;
      _loading = false;
    });
  }

  void _openPdfLink(String title, String url) {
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
            Text(title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite900,
                )),
            const SizedBox(height: 8),
            const Text(
              'Le PDF s\'ouvre dans un navigateur connecté à la plateforme '
              'web (impression côté web). Copiez le lien ci-dessous.',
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
              child: Text(url,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    color: HelmPalette.graphite700,
                  )),
            ),
            const SizedBox(height: 12),
            GradientButton(
              label: 'Copier le lien',
              icon: Icons.copy_outlined,
              height: 42,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: url));
                if (ctx.mounted) Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text('Lien copié — collez-le dans un navigateur '
                      'connecté à la plateforme web.',
                      style: TextStyle(fontSize: 12.5)),
                ));
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<ReceptionBlock> all = _data?.blocks ?? const <ReceptionBlock>[];
    final List<ReceptionBlock> filtered = <ReceptionBlock>[
      for (final ReceptionBlock b in all)
        if (_filter == 'ALL' ||
            (_filter == 'RECEIVED' && b.received) ||
            (_filter == 'PENDING' && !b.received))
          b,
    ];
    final int receivedCount = all.where((ReceptionBlock b) => b.received).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Réception des épreuves',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '$receivedCount bloc(s) reçu(s) sur ${all.length} transmis',
                style: const TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Filtres (Tous / Reçus / En attente) ──
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: <Widget>[
              for (final ({String id, String label}) f in const <({String id, String label})>[
                (id: 'ALL', label: 'Tous'),
                (id: 'RECEIVED', label: 'Reçus'),
                (id: 'PENDING', label: 'En attente'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Material(
                    color: _filter == f.id
                        ? HelmPalette.navySite
                        : Colors.white,
                    borderRadius: BorderRadius.circular(19),
                    child: InkWell(
                      onTap: () => setState(() => _filter = f.id),
                      borderRadius: BorderRadius.circular(19),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(19),
                          border: Border.all(
                            color: _filter == f.id
                                ? HelmPalette.navySite
                                : HelmPalette.navySite.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Text(
                          f.label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: _filter == f.id
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: _filter == f.id
                                ? Colors.white
                                : HelmPalette.graphite700,
                          ),
                        ),
                      ),
                    ),
                  ),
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
                          width: double.infinity, height: 80, radius: 12),
                      const SizedBox(height: 8),
                    ],
                  ],
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: filtered.isEmpty
                      ? ListView(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          children: const <Widget>[
                            _EmptyCard(
                              message:
                                  'Aucun bloc d\'épreuves pour ce filtre. Les '
                                  'blocs transmis par la direction apparaîtront '
                                  'ici.',
                            ),
                          ],
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          children: <Widget>[
                            ...filtered.map((ReceptionBlock b) =>
                                _BlockCard(
                                  block: b,
                                  onPdf: () => _openPdfLink(
                                      'PDF du bloc — ${b.className ?? 'Bloc'}',
                                      _repo!.blockPdfUrl(b.id)),
                                  onSheetPdf: (ReceptionSheet s) =>
                                      _openPdfLink(
                                          'PDF épreuve — ${s.subjectName ?? s.title ?? 'Épreuve'}',
                                          _repo!.sheetPdfUrl(s.id)),
                                )),
                          ],
                        ),
                ),
        ),
      ],
    );
  }
}

class _BlockCard extends StatelessWidget {
  const _BlockCard({
    required this.block,
    required this.onPdf,
    required this.onSheetPdf,
  });

  final ReceptionBlock block;
  final VoidCallback onPdf;
  final void Function(ReceptionSheet) onSheetPdf;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg}) style =
        kBlockStatus[block.status] ?? kBlockStatus['DRAFT']!;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: block.received
              ? const Color(0xFF6D28D9).withValues(alpha: 0.45)
              : HelmPalette.borderLight,
        ),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  block.className ?? 'Classe',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: style.bg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: style.fg.withValues(alpha: 0.3)),
                ),
                child: Text(style.label,
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        color: style.fg)),
              ),
            ],
          ),
          if (block.teacherName != null)
            Text('Enseignant : ${block.teacherName}',
                style: const TextStyle(
                    fontSize: 10.5, color: HelmPalette.graphite500)),
          Text(
            '${block.sheetsCount} épreuve(s)'
            '${block.sentAt != null ? ' • Transmis le ${_frDate(block.sentAt)}' : ''}',
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite500),
          ),

          // Épreuves du bloc
          if (block.sheets.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            ...block.sheets.map(
              (ReceptionSheet s) => GestureDetector(
                onTap: () => onSheetPdf(s),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.description_outlined,
                          size: 13, color: HelmPalette.navy600),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          [s.subjectName, s.title].whereType<String>().join(' — '),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: HelmPalette.graphite700,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                      const Icon(Icons.download_outlined,
                          size: 13, color: HelmPalette.navy600),
                    ],
                  ),
                ),
              ),
            ),
          ],

          const SizedBox(height: 8),
          SizedBox(
            height: 30,
            child: TextButton.icon(
              onPressed: onPdf,
              icon: const Icon(Icons.print_outlined, size: 14),
              label: const Text('PDF du bloc (impression)',
                  style: TextStyle(fontSize: 11)),
              style: TextButton.styleFrom(
                foregroundColor: HelmPalette.navySite,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
            ),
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

String _frDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}
