import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'settings_repository.dart';
import 'settings_shared.dart';
import 'settings_tabs_business.dart';

// ═══════════════════════════════════════════════════════════════════════════
// MODULE PARAMÈTRES DES PORTAILS MÉTIER — réplique de la page web
// /app/<portail>/settings (StaffPortalSignaturePage) :
//   • Secrétaire            → /app/secretaire/settings
//   • Secrétaire-comptable  → /app/secretaire-comptable/settings
//     (signature sur les reçus de paiement + reçus d'achat Academia Shop)
//   • Comptable             → /app/comptable/settings (idem reçus)
//   • Surveillant           → /app/surveillant/settings
//   • Censeur               → /app/censeur/settings
//
// ⭐ Parité web 2026-12-08 : chaque métier enregistre SA signature UNE FOIS
// (self-service JWT sur /hr/my-signature → staff.signatureDataUrl) — elle
// s'applique automatiquement sur les documents officiels de son métier.
// ═══════════════════════════════════════════════════════════════════════════

class StaffSignatureModuleScreen extends ConsumerStatefulWidget {
  const StaffSignatureModuleScreen({
    super.key,
    required this.roleLabel,
    this.applicationHint,
  });

  /// Libellé du métier, ex. « de secrétaire » (identique au web).
  final String roleLabel;

  /// Phrase d'application, ex. « sur les reçus de paiement et les reçus d'achat ».
  final String? applicationHint;

  @override
  ConsumerState<StaffSignatureModuleScreen> createState() =>
      _StaffSignatureModuleScreenState();
}

class _StaffSignatureModuleScreenState
    extends ConsumerState<StaffSignatureModuleScreen> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, dynamic>? _state;

  final GlobalKey<SignaturePadState> _padKey = GlobalKey<SignaturePadState>();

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
      final Map<String, dynamic>? data = await _repo!.mySignature();
      if (!mounted) return;
      setState(() {
        _state = data;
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

  Future<void> _save() async {
    final String? dataUrl = await _padKey.currentState?.exportDataUrl();
    if (dataUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Dessinez votre signature avant d\u2019enregistrer'),
        backgroundColor: HelmPalette.amber,
      ));
      return;
    }
    setState(() => _saving = true);
    final bool ok = await _repo!
        .saveMySignature(<String, dynamic>{'signatureDataUrl': dataUrl});
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Signature enregistrée — appliquée automatiquement ${widget.applicationHint ?? 'sur vos documents officiels'}'
          : 'Erreur lors de l\u2019enregistrement de la signature'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  Future<void> _delete() async {
    setState(() => _saving = true);
    final bool ok = await _repo!.deleteMySignature();
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Signature supprimée' : 'Erreur lors de la suppression'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final String? staffName = '${_state?['staffName'] ?? ''}'.trim();
    final String? position = '${_state?['position'] ?? ''}'.trim();
    final String? current = _state?['signatureDataUrl'];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: <Widget>[
        // ── En-tête du module (miroir StaffPortalSignaturePage) ──
        Row(
          children: <Widget>[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xFFEEF2FF),
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.settings_outlined,
                  size: 20, color: Color(0xFF4F46E5)),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Paramètres',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                  Text(
                    'Signature et informations de votre compte professionnel.',
                    style: TextStyle(
                        fontSize: 11, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // ── Carte « Ma signature » ──
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(Icons.draw_outlined,
                        size: 17, color: Color(0xFF4F46E5)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Ma signature ${widget.roleLabel}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  if (current != null && current.isNotEmpty)
                    const StatusBadge(
                      label: 'Enregistrée',
                      bg: Color(0xFFECFDF5),
                      fg: Color(0xFF047857),
                    ),
                ],
              ),
              const SizedBox(height: 10),

              if (_loading) ...<Widget>[
                const ShimmerBox(width: double.infinity, height: 180, radius: 12),
              ] else if (_error != null) ...<Widget>[
                SettingsNotice(error: true, text: _error!),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Réessayer',
                        style: TextStyle(fontSize: 12)),
                  ),
                ),
              ] else if (staffName.isEmpty &&
                  (current == null || current.isEmpty)) ...<Widget>[
                const SettingsNotice(
                  error: true,
                  text:
                      'Aucun dossier personnel (staff) n\u2019est relié à votre compte — '
                      'la signature ne peut pas être enregistrée. Contactez le '
                      'promoteur pour créer votre fiche dans le module Personnel RH.',
                ),
              ] else ...<Widget>[
                if (staffName.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      position.isNotEmpty
                          ? '$staffName · $position'
                          : staffName,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite700,
                      ),
                    ),
                  ),
                const SettingsNotice(
                  text:
                      'Dessinez votre signature UNE FOIS : elle est appliquée '
                      'automatiquement sur vos documents officiels.',
                ),
                const SizedBox(height: 10),
                if (current != null && current.isNotEmpty) ...<Widget>[
                  const Text(
                    'SIGNATURE ACTUELLE',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite500,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFA7F3D0)),
                    ),
                    child: _SignaturePreview(dataUrl: current),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Pour la remplacer, dessinez une nouvelle signature ci-dessous.',
                    style: TextStyle(
                        fontSize: 10, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(height: 10),
                ],
                SignaturePad(key: _padKey, initialDataUrl: current),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                            backgroundColor: HelmPalette.navySite),
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.save_outlined, size: 16),
                        label: const Text('Enregistrer ma signature',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ),
                    if (current != null && current.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _saving ? null : _delete,
                        icon: const Icon(Icons.delete_outline, size: 16),
                        label: const Text('Supprimer',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Aperçu d'une signature enregistrée (data URL base64 → Image.memory).
class _SignaturePreview extends StatelessWidget {
  const _SignaturePreview({required this.dataUrl});

  final String dataUrl;

  @override
  Widget build(BuildContext context) {
    Uint8List? bytes;
    try {
      final String b64 = dataUrl.contains(',')
          ? dataUrl.split(',')[1]
          : dataUrl;
      bytes = base64Decode(b64);
    } catch (_) {
      bytes = null;
    }
    if (bytes == null) {
      return const SizedBox(
        height: 96,
        child: Center(
          child: Text(
            'Aperçu indisponible (signature enregistrée)',
            style: TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite500),
          ),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.memory(
        bytes,
        height: 96,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const SizedBox(
          height: 96,
          child: Center(
            child: Text(
              'Aperçu indisponible (signature enregistrée)',
              style: TextStyle(
                  fontSize: 10.5, color: HelmPalette.graphite500),
            ),
          ),
        ),
      ),
    );
  }
}
