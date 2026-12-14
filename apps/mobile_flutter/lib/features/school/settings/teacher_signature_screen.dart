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
// MODULE PARAMÈTRES ENSEIGNANT — réplique de la page web
// /app/teacher/parametres (LOT 217) : MA SIGNATURE NUMÉRIQUE.
//
// ⭐ FIX 2026-12-14 — « Aucun dossier personnel (staff) n'est relié à votre
// compte » : le module Paramètres enseignant appelait /hr/my-signature
// (table staff — les comptes enseignants n'ont PAS de fiche staff.userId,
// même quand ils sont bien affectés côté RH). La version web enseignant
// utilise /pedagogy-space/teacher-signature → teachers.signatureUrl,
// avec résolution serveur resolveTeacherId (profil du CALLER prime).
//
// Endpoints (identiques au web) :
//   GET    /pedagogy-space/teacher-signature?userId=…  → { signatureUrl,
//           hasTeacherProfile, teacherId? }
//   POST   /pedagogy-space/teacher-signature { userId, signatureUrl }
//   DELETE /pedagogy-space/teacher-signature?userId=…
//
// La signature enregistrée est récupérée AUTOMATIQUEMENT par le système au
// niveau des bulletins (d'évaluation, trimestriels, annuels) — interface et
// PDF : plus d'aller-retour avec le directeur.
// ═══════════════════════════════════════════════════════════════════════════

class TeacherSignatureScreen extends ConsumerStatefulWidget {
  const TeacherSignatureScreen({super.key});

  @override
  ConsumerState<TeacherSignatureScreen> createState() =>
      _TeacherSignatureScreenState();
}

class _TeacherSignatureScreenState extends ConsumerState<TeacherSignatureScreen> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  bool _hasTeacherProfile = true;
  String? _savedSignature;
  String? _feedbackOk;
  String? _feedbackError;

  final GlobalKey<SignaturePadState> _padKey = GlobalKey<SignaturePadState>();

  String get _userId => ref.read(authControllerProvider).user?.id ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _feedbackOk = null;
      _feedbackError = null;
    });
    if (_userId.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    _repo ??= SettingsRepository(ref.read(apiClientProvider).dio);
    try {
      final Map<String, dynamic>? data = await _repo!.teacherSignature(_userId);
      if (!mounted) return;
      setState(() {
        _savedSignature = data?['signatureUrl'] as String?;
        final dynamic has = data?['hasTeacherProfile'];
        _hasTeacherProfile = has is bool ? has : true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _savedSignature = null;
        _feedbackError = 'Erreur de chargement : $e';
      });
    }
  }

  Future<void> _save() async {
    final String? dataUrl = await _padKey.currentState?.exportDataUrl();
    if (dataUrl == null || dataUrl.isEmpty) {
      setState(() {
        _feedbackOk = null;
        _feedbackError =
            'Veuillez dessiner votre signature avant d\u2019enregistrer.';
      });
      return;
    }
    setState(() {
      _saving = true;
      _feedbackOk = null;
      _feedbackError = null;
    });
    try {
      await _repo!.saveTeacherSignature(_userId, dataUrl);
      if (!mounted) return;
      setState(() {
        _savedSignature = dataUrl;
        _saving = false;
        _feedbackOk =
            '✅ Signature enregistrée à votre nom — elle sera automatiquement '
            'apposée sur vos bulletins.';
      });
      _padKey.currentState?.clear();
      _load();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _feedbackError = 'Erreur lors de l\u2019enregistrement : $e';
      });
    }
  }

  Future<void> _delete() async {
    setState(() {
      _saving = true;
      _feedbackOk = null;
      _feedbackError = null;
    });
    try {
      await _repo!.deleteTeacherSignature(_userId);
      if (!mounted) return;
      setState(() {
        _savedSignature = null;
        _saving = false;
        _feedbackOk =
            'Signature supprimée — redessinez-la pour réactiver l\u2019apposition '
            'automatique.';
      });
      _load();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _feedbackError = 'Erreur lors de la suppression : $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: <Widget>[
        // ── En-tête (miroir web) ──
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
              child: const Icon(Icons.draw_outlined,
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
                    'Ma signature numérique — dessinée une fois, apposée '
                    'automatiquement.',
                    style: TextStyle(
                        fontSize: 11, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // ── Bandeau explicatif (texte web exact) ──
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFDBEAFE)),
          ),
          child: const Text(
            'Votre signature est liée à votre profil et enregistrée en votre '
            'nom. Le système la récupère automatiquement au niveau des '
            'bulletins (d\u2019évaluation, trimestriel, annuel) — dans '
            'l\u2019interface comme sur le PDF généré. Vous n\u2019avez plus '
            'rien à signer manuellement : pas d\u2019envoi du directeur, pas '
            'd\u2019aller-retour.',
            style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: HelmPalette.graphite700),
          ),
        ),
        const SizedBox(height: 14),

        // ── Carte signature ──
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
                  const Expanded(
                    child: Text(
                      'Ma signature',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  if (_savedSignature != null && _savedSignature!.isNotEmpty)
                    const StatusBadge(
                      label: 'Enregistrée',
                      bg: Color(0xFFECFDF5),
                      fg: Color(0xFF047857),
                    ),
                ],
              ),
              const SizedBox(height: 10),

              if (_loading) ...<Widget>[
                const ShimmerBox(
                    width: double.infinity, height: 160, radius: 12),
              ] else if (!_hasTeacherProfile) ...<Widget>[
                const SizedBox(height: 8),
                const Center(
                  child: Text(
                    'Aucun profil enseignant n\u2019est lié à votre compte — '
                    'impossible d\u2019enregistrer une signature. Contactez '
                    'l\u2019administration de votre école.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 12.5, color: HelmPalette.graphite500),
                  ),
                ),
                const SizedBox(height: 8),
              ] else ...<Widget>[
                // Signature actuelle
                if (_savedSignature != null && _savedSignature!.isNotEmpty) ...<Widget>[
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
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: _TeacherSignaturePreview(dataUrl: _savedSignature!),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Pour la remplacer, dessinez une nouvelle signature '
                    'ci-dessous puis enregistrez.',
                    style: TextStyle(
                        fontSize: 10.5, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(height: 10),
                ],

                // Zone de dessin
                Text(
                  _savedSignature != null && _savedSignature!.isNotEmpty
                      ? 'NOUVELLE SIGNATURE'
                      : 'DESSINEZ VOTRE SIGNATURE',
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite500,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 6),
                SignaturePad(key: _padKey, initialDataUrl: null),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB)),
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
                            fontSize: 12.5, fontWeight: FontWeight.w700)),
                  ),
                ),
                if (_savedSignature != null && _savedSignature!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: HelmPalette.crimson600,
                        side: BorderSide(
                            color: HelmPalette.crimson600.withValues(alpha: 0.4)),
                      ),
                      onPressed: _saving ? null : _delete,
                      icon: const Icon(Icons.delete_outline, size: 16),
                      label: const Text('Supprimer ma signature',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ],

              // Feedback (textes web exacts)
              if (_feedbackOk != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(_feedbackOk!,
                    style: const TextStyle(
                        fontSize: 11.5, color: Color(0xFF059669))),
              ],
              if (_feedbackError != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(_feedbackError!,
                    style: const TextStyle(
                        fontSize: 11.5, color: HelmPalette.crimson600)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Aperçu d'une signature enregistrée (data URL base64 → Image.memory).
class _TeacherSignaturePreview extends StatelessWidget {
  const _TeacherSignaturePreview({required this.dataUrl});

  final String dataUrl;

  @override
  Widget build(BuildContext context) {
    Uint8List? bytes;
    try {
      final String b64 =
          dataUrl.contains(',') ? dataUrl.split(',')[1] : dataUrl;
      bytes = base64Decode(b64);
    } catch (_) {
      bytes = null;
    }
    if (bytes == null) {
      return const SizedBox(
        height: 90,
        child: Center(
          child: Text('Aperçu indisponible',
              style: TextStyle(
                  fontSize: 10.5, color: HelmPalette.graphite500)),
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
          height: 90,
          child: Center(
            child: Text('Aperçu indisponible',
                style: TextStyle(
                    fontSize: 10.5, color: HelmPalette.graphite500)),
          ),
        ),
      ),
    );
  }
}
