import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:typed_data';

import '../../core/api/api_client.dart';
// ⭐ apiClientProvider est défini dans auth_controller.dart (Provider<ApiClient>).
import '../../core/auth/auth_controller.dart';
import '../../core/export/export_service.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 10 « Documents » — ⭐ 2026-12-14 (retour direction) :
//   • SUPPRIMÉS : « Attestation de paiement », « Bulletin de notes » et
//     « Carnet de liaison » (cartes statiques « À venir ») ;
//   • le CERTIFICAT DE SCOLARITÉ devient RÉEL : quand l'école génère le
//     certificat (module élève → Certificats de Scolarité), le PDF est
//     archivé côté serveur et apparaît ICI —
//       « Visualiser » → aperçu PDF in-app (ExportService.viewRemotePdf) ;
//       « Télécharger » → enregistrement dans Téléchargements (MediaStore) ;
//     le parent est notifié (cloche + push) à chaque nouveau certificat.
//   • ⭐ 2026-12-14 (2ᵉ passe) — DEMANDE DE CERTIFICAT : le parent demande
//     un certificat de scolarité depuis cet écran (« Demander un
//     certificat ») — l'école reçoit la demande (notification + sonnerie),
//     l'approuve, génère le certificat via son flux existant, et le parent
//     le reçoit ICI (Visualiser + Télécharger). Suivi du statut : en
//     attente / approuvée / livrée / refusée.
// ═══════════════════════════════════════════════════════════════════════════

class ParentDocumentsScreen extends ConsumerStatefulWidget {
  const ParentDocumentsScreen({super.key});

  @override
  ConsumerState<ParentDocumentsScreen> createState() =>
      _ParentDocumentsScreenState();
}

class _ParentDocumentsScreenState extends ConsumerState<ParentDocumentsScreen> {
  ParentRepository? _repo;
  bool _loading = false;
  String? _error;
  List<Map<String, dynamic>> _docs = const <Map<String, dynamic>>[];

  // ⭐ DEMANDES de certificat (suivi côté parent).
  bool _requestsLoading = false;
  bool _requesting = false;
  List<Map<String, dynamic>> _requests = const <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    // Premier chargement différé d'un frame (ref lisible seulement monté).
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  ParentRepository get _orCreateRepo =>
      _repo ??= ParentRepository(ref.read(apiClientProvider).dio);

  List<Map<String, dynamic>> get _children => ref.read(childrenProvider);

  String _childIdOf(Map<String, dynamic> c) =>
      '${c['id'] ?? c['studentId'] ?? ''}';

  Future<void> _load() async {
    final List<Map<String, dynamic>> children = _children;
    if (children.isEmpty) {
      if (mounted) {
        setState(() {
          _docs = const <Map<String, dynamic>>[];
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    final int? selected = ref.read(selectedChildIndexProvider);
    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final String childId = _childIdOf(children[idx]);
    if (childId.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<Map<String, dynamic>> docs =
          await _orCreateRepo.childDocuments(childId);
      if (!mounted) return;
      setState(() {
        _docs = docs;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Impossible de charger les documents — vérifiez la connexion.';
      });
    }
    await _loadRequests();
  }

  /// ⭐ DEMANDES — suivi non bloquant (échec silencieux : la liste docs
  ///    reste la source principale).
  Future<void> _loadRequests() async {
    setState(() => _requestsLoading = true);
    try {
      final List<Map<String, dynamic>> rows =
          await _orCreateRepo.certificateRequests();
      if (!mounted) return;
      setState(() {
        _requests = rows;
        _requestsLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _requestsLoading = false);
    }
  }

  /// ⭐ DEMANDER un certificat de scolarité pour l'enfant affiché.
  Future<void> _requestCertificate() async {
    final List<Map<String, dynamic>> children = _children;
    if (children.isEmpty) return;
    final int? selected = ref.read(selectedChildIndexProvider);
    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final String childId = _childIdOf(children[idx]);
    if (childId.isEmpty) return;
    setState(() => _requesting = true);
    try {
      await _orCreateRepo.requestCertificate(childId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Demande envoyée à l\u2019école — vous serez notifié(e) dès que le certificat sera disponible.'),
        backgroundColor: HelmPalette.emeraldDeep,
        behavior: SnackBarBehavior.floating,
      ));
      await _loadRequests();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Demande impossible : ${e.toString().split(':').last.trim()}'),
        backgroundColor: HelmPalette.crimson600,
        behavior: SnackBarBehavior.floating,
      ));
    }
    if (mounted) setState(() => _requesting = false);
  }

  Future<void> _selectChild(int i) async {
    ref.read(selectedChildIndexProvider.notifier).state = i;
    await _load();
  }

  String _childName(Map<String, dynamic> c) =>
      '${(c['firstName'] ?? '').toString()} ${(c['lastName'] ?? '').toString()}'
          .trim();

  String _fmtDate(String? iso) {
    final DateTime? d = DateTime.tryParse(iso ?? '');
    if (d == null) return '';
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  String _fmtSize(dynamic bytes) {
    final num? b = bytes is num ? bytes : num.tryParse('${bytes ?? ''}');
    if (b == null || b <= 0) return '';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} Ko';
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} Mo';
  }

  /// Visualiser le PDF in-app (téléchargement authentifié → viewer).
  Future<void> _viewDoc(Map<String, dynamic> d) async {
    final String path = (d['downloadUrl'] ?? '').toString();
    if (path.isEmpty) return;
    await ExportService.viewRemotePdf(
      context,
      client: ref.read(apiClientProvider),
      method: 'GET',
      path: path,
      fallbackFileName:
          (d['fileName'] ?? 'certificat_scolarite.pdf').toString(),
      loaderLabel: 'Ouverture du certificat…',
    );
  }

  /// Télécharger → enregistrement dans « Téléchargements » (MediaStore).
  Future<void> _downloadDoc(Map<String, dynamic> d) async {
    final String path = (d['downloadUrl'] ?? '').toString();
    if (path.isEmpty) return;
    final ApiClient client = ref.read(apiClientProvider);
    final String fileName =
        (d['fileName'] ?? 'certificat_scolarite.pdf').toString();
    await ExportService.runWithLoader(
      context,
      'Téléchargement du certificat…',
      'Certificat enregistré dans Téléchargements.',
      () async {
        final Response<dynamic> res = await client.dio.get<List<int>>(
          path,
          options: Options(responseType: ResponseType.bytes),
        );
        final dynamic data = res.data;
        final Uint8List bytes = data is Uint8List
            ? data
            : Uint8List.fromList((data as List<int>?) ?? const <int>[]);
        if (bytes.isEmpty) throw Exception('PDF vide');
        final bool saved = await ExportService.saveToDownloads(
          bytes: bytes,
          fileName: fileName,
          allowShareFallback: true,
        );
        return saved;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);

    return SafeArea(
      child: RefreshIndicator(
        color: HelmPalette.navySite,
        onRefresh: _load,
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
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Documents',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        Text(
                          'Certificats de scolarité générés par l\u2019école',
                          style: TextStyle(
                            fontSize: 12,
                            color: HelmPalette.graphite500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // ── Sélecteur d'enfant ──
            if (children.isNotEmpty)
              FadeSlideIn(
                delay: const Duration(milliseconds: 30),
                child: SizedBox(
                  height: 38,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: children.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (BuildContext ctx, int i) {
                      final bool active =
                          i == clampIdx(ref.watch(selectedChildIndexProvider) ?? 0,
                              children.length - 1);
                      return GestureDetector(
                        onTap: () => _selectChild(i),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: active
                                ? HelmPalette.navySite
                                : Colors.white,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: active
                                  ? HelmPalette.navySite
                                  : HelmPalette.borderInput,
                            ),
                          ),
                          child: Text(
                            _childName(children[i]),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: active
                                  ? Colors.white
                                  : HelmPalette.graphite700,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            const SizedBox(height: 14),

            // ⭐ DEMANDE DE CERTIFICAT — bouton + suivi du statut
            FadeSlideIn(
              delay: const Duration(milliseconds: 60),
              child: _requestBlock(children),
            ),
            const SizedBox(height: 14),

            // ── Contenu ──
            if (children.isEmpty)
              const HelmCard(
                child: Text(
                  'Aucun enfant lié à votre compte — les documents de vos '
                  'enfants apparaîtront ici.',
                  style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: HelmPalette.graphite700),
                ),
              )
            else if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 42),
                child: Center(
                  child: Column(
                    children: <Widget>[
                      CircularProgressIndicator(strokeWidth: 2),
                      SizedBox(height: 14),
                      Text(
                        'Chargement des certificats…',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite700),
                      ),
                    ],
                  ),
                ),
              )
            else if (_error != null)
              HelmCard(
                borderColor: HelmPalette.crimson500.withValues(alpha: 0.4),
                child: Column(
                  children: <Widget>[
                    Text(_error!,
                        style: const TextStyle(
                            fontSize: 12.5, color: HelmPalette.crimson600)),
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Réessayer'),
                    ),
                  ],
                ),
              )
            else if (_docs.isEmpty)
              HelmCard(
                borderColor: HelmPalette.goldSite.withValues(alpha: 0.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Icon(Icons.info_outline,
                        size: 18, color: HelmPalette.goldText),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _hasActiveRequest
                            ? 'Votre demande est enregistrée — le certificat '
                                'apparaîtra ici dès que l\u2019école l\u2019aura '
                                'généré (avec une notification).'
                            : 'Aucun certificat de scolarité disponible pour '
                                'l\u2019instant. Demandez-le avec le bouton '
                                '« Demander un certificat » : l\u2019école '
                                'recevra votre demande et générera le certificat.',
                        style: const TextStyle(
                            fontSize: 12,
                            height: 1.45,
                            color: HelmPalette.graphite700),
                      ),
                    ),
                  ],
                ),
              )
            else
              for (int i = 0; i < _docs.length; i++)
                FadeSlideIn(
                  delay: Duration(milliseconds: 40 + i * 40),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _certCard(_docs[i]),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  // ── ⭐ DEMANDES — getters & bloc UI ──────────────────────────────────────

  String? get _currentChildId {
    final List<Map<String, dynamic>> children = _children;
    if (children.isEmpty) return null;
    final int? selected = ref.read(selectedChildIndexProvider);
    final int idx = clampIdx(selected ?? 0, children.length - 1);
    return _childIdOf(children[idx]);
  }

  Map<String, dynamic>? get _latestRequest {
    final String? cid = _currentChildId;
    if (cid == null) return null;
    for (final Map<String, dynamic> r in _requests) {
      if ('${r['studentId'] ?? ''}' == cid) return r;
    }
    return null;
  }

  bool get _hasActiveRequest {
    final String? st = _latestRequest?['status']?.toString();
    return st == 'PENDING' || st == 'APPROVED';
  }

  Widget _requestBlock(List<Map<String, dynamic>> children) {
    if (children.isEmpty) return const SizedBox.shrink();
    final Map<String, dynamic>? req = _latestRequest;
    final String? status = req?['status']?.toString();
    final bool active = status == 'PENDING' || status == 'APPROVED';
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
                  color: HelmPalette.navySite.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(HelmRadius.field),
                ),
                child: const Icon(Icons.workspace_premium_outlined,
                    size: 19, color: HelmPalette.navySite),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Certificat de scolarité',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    Text(
                      'Demandez-le à l\u2019école en un clic',
                      style: TextStyle(
                          fontSize: 11, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (req != null) ...<Widget>[
            _requestStatusRow(status ?? ''),
            if (status == 'REJECTED' &&
                '${req['rejectionReason'] ?? ''}'.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Motif : ${req['rejectionReason']}',
                  style: const TextStyle(
                      fontSize: 11, color: HelmPalette.crimson600),
                ),
              ),
            const SizedBox(height: 12),
          ],
          if (!active)
            GradientButton(
              label: 'Demander un certificat de scolarité',
              icon: Icons.send_outlined,
              loading: _requesting,
              onPressed: _requestCertificate,
              height: 44,
            )
          else
            Text(
              status == 'PENDING'
                  ? 'Demande en attente — l\u2019école va la traiter.'
                  : 'Demande approuvée — le certificat arrive.',
              style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite700),
            ),
        ],
      ),
    );
  }

  Widget _requestStatusRow(String status) {
    final String label;
    final Color color;
    final IconData icon;
    switch (status) {
      case 'APPROVED':
        label = 'Approuvée — en préparation';
        color = HelmPalette.emeraldDeep;
        icon = Icons.check_circle_outline;
        break;
      case 'COMPLETED':
        label = 'Livrée — voir ci-dessous';
        color = HelmPalette.emeraldDeep;
        icon = Icons.verified_outlined;
        break;
      case 'REJECTED':
        label = 'Refusée';
        color = HelmPalette.crimson600;
        icon = Icons.cancel_outlined;
        break;
      case 'PENDING':
      default:
        label = 'En attente de l\u2019école';
        color = HelmPalette.goldText;
        icon = Icons.schedule;
    }
    return Row(
      children: <Widget>[
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _certCard(Map<String, dynamic> d) {
    final String name = (d['fileName'] ?? 'certificat_scolarite.pdf').toString();
    final String date = _fmtDate(d['createdAt']?.toString());
    final String size = _fmtSize(d['fileSize']);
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
                  color: HelmPalette.navySite.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(HelmRadius.field),
                ),
                child: const Icon(Icons.file_present_outlined,
                    size: 19, color: HelmPalette.navySite),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Certificat de scolarité',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    Text(
                      <String>[
                        if (date.isNotEmpty) 'Délivré le $date',
                        if (size.isNotEmpty) size,
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 11,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ],
                ),
              ),
              statusBadge('PDF', HelmPalette.emeraldDeep, fontSize: 9.5),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _viewDoc(d),
                  icon: const Icon(Icons.visibility_outlined, size: 16),
                  label: const Text('Visualiser',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: HelmPalette.navySite,
                    side: BorderSide(color: HelmPalette.borderInput),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _downloadDoc(d),
                  icon: const Icon(Icons.download_outlined, size: 16),
                  label: const Text('Télécharger',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                  style: FilledButton.styleFrom(
                    backgroundColor: HelmPalette.navySite,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
