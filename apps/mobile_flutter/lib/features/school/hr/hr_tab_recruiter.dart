import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_recruiter_api.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Recruteur » (RecruiterSettingsWorkspace web).
//   • GET    /hr/recruitment/recruiter-profile?tenantId=
//   • PUT    /hr/recruitment/recruiter-profile — identité du recruteur
//     (promoteur / RH dédié / délégataire), contacts et signature —
//     personnalisent les e-mails envoyés aux candidats.
//   • DELETE /hr/recruitment/recruiter-profile — désactiver le profil
//     (recruitment.controller L373 — les emails repassent aux paramètres par
//     défaut, comme le bouton « Désactiver » web).
//
// ⭐ 2026-12-09 — PARITÉ WEB ↔ MOBILE :
//   • Sélecteur de membre du personnel (GET /hr/staff) avec auto-remplissage
//     nom / e-mail (miroir web handleStaffChange L138-149).
//   • Signature des emails (textarea signatureText — footer des emails
//     candidats, recruitment-email-templates.ts L208-219).
//   • Logo de signature (signatureLogoUrl — image sélectionnée depuis la
//     galerie, même mécanique que la photo du personnel).
//   • Préférences d'entretien (format par défaut + délai min. heures).
// ═══════════════════════════════════════════════════════════════════════════

class HrRecruiterTab extends ConsumerStatefulWidget {
  const HrRecruiterTab({super.key});

  @override
  ConsumerState<HrRecruiterTab> createState() => _HrRecruiterTabState();
}

class _HrRecruiterTabState extends ConsumerState<HrRecruiterTab> {
  HrRepository? _repo;
  HrRecruiterApi? _api;
  bool _loading = true;
  bool _busy = false;
  Map<String, dynamic>? _profile;
  List<HrStaff> _staff = const <HrStaff>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      _api ??= HrRecruiterApi(ref.read(apiClientProvider).dio);
      final Map<String, dynamic>? profile =
          await _repo!.recruiterProfile(tenantId);
      // Membre du personnel — alimente le sélecteur du profil
      // (RH dédié / délégataire) avec auto-remplissage.
      final List<HrStaff> staff = await _repo!.staff(tenantId);
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _staff = staff;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ── Édition du profil recruteur (PUT recruiter-profile) ──
  Future<void> _openEditSheet() async {
    await hrShowSheet(
      context,
      builder: (_) => _RecruiterFormSheet(
        profile: _profile,
        staff: _staff,
        onSubmit: (Map<String, dynamic> payload) async {
          await _repo!.updateRecruiterProfile(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Profil recruteur enregistré.');
          _load();
        },
      ),
    );
  }

  // ── Désactivation du profil (DELETE recruiter-profile — miroir web
  //    handleDeactivate L191-221 : les emails candidats repassent aux
  //    paramètres par défaut) ──
  Future<void> _deactivateProfile() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || _api == null) return;
    final bool ok = await hrConfirm(
      context,
      title: 'Désactiver le profil recruteur',
      message: 'Le profil de recruteur sera désactivé : les emails envoyés aux '
          'candidats utiliseront les paramètres par défaut de la plateforme.',
      confirmLabel: 'Désactiver',
      danger: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _api!.deactivateRecruiterProfile(tenantId);
      if (mounted) hrToast(context, 'Profil de recruteur désactivé.');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la désactivation.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 190, radius: 14),
        ],
      );
    }
    final bool hasProfile = _profile != null &&
        ((_profile!['recruiterName'] ?? _profile!['name'] ?? _profile!['fullName']) != null ||
            (_profile!['email'] ?? _profile!['contactEmail']) != null);
    final String signatureText = '${_profile?['signatureText'] ?? ''}';
    final String logoUrl = '${_profile?['signatureLogoUrl'] ?? ''}';
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HrSectionHeader(title: 'Identité du recruteur'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: hasProfile
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      HrInfoRow(
                        label: 'Nom',
                        value:
                            '${_profile!['recruiterName'] ?? _profile!['name'] ?? _profile!['fullName'] ?? '—'}',
                      ),
                      HrInfoRow(
                        label: 'Fonction',
                        value:
                            '${_profile!['function'] ?? _profile!['position'] ?? _profile!['functionLabel'] ?? '—'}',
                      ),
                      HrInfoRow(
                        label: 'E-mail',
                        value:
                            '${_profile!['email'] ?? _profile!['contactEmail'] ?? '—'}',
                      ),
                      HrInfoRow(
                        label: 'Téléphone',
                        value:
                            '${_profile!['phone'] ?? _profile!['contactPhone'] ?? '—'}',
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          const HrStatusBadge(
                              label: 'Signature',
                              bg: Color(0xFFDCFCE7),
                              fg: Color(0xFF166534)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              (signatureText.trim().isNotEmpty ||
                                      (_profile!['signatureDataUrl'] ??
                                              _profile!['signatureUrl']) !=
                                          null)
                                  ? 'Signature du recruteur enregistrée — '
                                      'apposée sur les e-mails candidats'
                                  : 'Aucune signature — complétez la signature '
                                      'des emails ci-dessous',
                              style: const TextStyle(
                                  fontSize: 10,
                                  color: HelmPalette.graphite500),
                            ),
                          ),
                        ],
                      ),
                      if (signatureText.trim().isNotEmpty) ...<Widget>[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: HelmPalette.mist.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: HelmPalette.borderLight),
                          ),
                          child: Text(
                            signatureText,
                            style: const TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite700,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                      if (logoUrl.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 10),
                        Row(
                          children: <Widget>[
                            const HrStatusBadge(
                                label: 'Logo',
                                bg: Color(0xFFDBEAFE),
                                fg: HelmPalette.navy800),
                            const SizedBox(width: 8),
                            Container(
                              height: 34,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border:
                                    Border.all(color: HelmPalette.borderLight),
                              ),
                              child: logoUrl.startsWith('data:image')
                                  ? _LogoImage(dataUrl: logoUrl)
                                  : Image.network(
                                      logoUrl,
                                      height: 30,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, __, ___) => const Text(
                                          'Aperçu indisponible',
                                          style: TextStyle(
                                              fontSize: 9.5,
                                              color:
                                                  HelmPalette.graphite500)),
                                    ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  )
                : const Text(
                    'Aucun profil recruteur configuré — définissez l\u2019identité '
                    'du recruteur (promoteur, RH dédié ou délégataire), ses '
                    'contacts et sa signature pour personnaliser les e-mails '
                    'envoyés aux candidats.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: HelmPalette.graphite500,
                      height: 1.5,
                    ),
                  ),
          ),
          const SizedBox(height: 14),
          FadeSlideIn(
            child: GradientButton(
              label: hasProfile
                  ? 'Modifier le profil recruteur'
                  : 'Configurer le profil recruteur',
              icon: Icons.badge_outlined,
              height: 44,
              onPressed: _openEditSheet,
            ),
          ),
          if (hasProfile) ...<Widget>[
            const SizedBox(height: 10),
            FadeSlideIn(
              child: SizedBox(
                height: 44,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: HelmPalette.crimson600,
                    side: BorderSide(
                        color: HelmPalette.crimson600.withValues(alpha: 0.4)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: _busy ? null : _deactivateProfile,
                  icon: _busy
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child:
                              CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.power_settings_new, size: 16),
                  label: const Text(
                    'Désactiver le profil',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          const HrEmptyState(
            message:
                'La signature manuscrite (dessin) se configure depuis le web '
                '(RH > Recruteur) — ici vous gérez l\u2019identité, la signature '
                'des emails et la désactivation du profil.',
            icon: Icons.info_outline,
          ),
        ],
      ),
    );
  }
}

/// PNG data URL → bytes pour l'aperçu du logo (sans dépendance externe).
class _LogoImage extends StatelessWidget {
  const _LogoImage({required this.dataUrl});

  final String dataUrl;

  @override
  Widget build(BuildContext context) {
    Uint8List? bytes;
    try {
      final int comma = dataUrl.indexOf(',');
      if (comma > 0) {
        bytes = base64Decode(dataUrl.substring(comma + 1));
      }
    } catch (_) {
      bytes = null;
    }
    if (bytes == null) {
      return const Text('Aperçu indisponible',
          style: TextStyle(fontSize: 9.5, color: HelmPalette.graphite500));
    }
    return Image.memory(bytes, height: 30, fit: BoxFit.contain);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « profil recruteur » (UpsertRecruiterProfileDto — dto/index.ts
// L957-969) : type, staff (RH dédié / délégataire), nom, fonction, email,
// téléphone, signature des emails, logo, préférences d'entretien.
// ─────────────────────────────────────────────────────────────────────────────
class _RecruiterFormSheet extends StatefulWidget {
  const _RecruiterFormSheet({
    required this.profile,
    required this.staff,
    required this.onSubmit,
  });

  final Map<String, dynamic>? profile;
  final List<HrStaff> staff;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_RecruiterFormSheet> createState() => _RecruiterFormSheetState();
}

class _RecruiterFormSheetState extends State<_RecruiterFormSheet> {
  final ImagePicker _picker = ImagePicker();
  late final TextEditingController _name = TextEditingController(
      text: '${widget.profile?['recruiterName'] ?? widget.profile?['name'] ?? widget.profile?['fullName'] ?? ''}');
  late final TextEditingController _function = TextEditingController(
      text: '${widget.profile?['function'] ?? widget.profile?['position'] ?? widget.profile?['functionLabel'] ?? ''}');
  late final TextEditingController _email = TextEditingController(
      text: '${widget.profile?['email'] ?? widget.profile?['contactEmail'] ?? ''}');
  late final TextEditingController _phone = TextEditingController(
      text: '${widget.profile?['phone'] ?? widget.profile?['contactPhone'] ?? ''}');
  late final TextEditingController _signatureText = TextEditingController(
      text: '${widget.profile?['signatureText'] ?? ''}');
  late String _recruiterType = '${widget.profile?['recruiterType'] ?? 'PROMOTER'}';
  late String? _staffId = '${widget.profile?['staffId'] ?? ''}'.isEmpty
      ? null
      : '${widget.profile?['staffId']}';
  late String _interviewFormat =
      '${widget.profile?['defaultInterviewFormat'] ?? 'Visioconférence'}';
  late final TextEditingController _interviewDelay = TextEditingController(
      text: widget.profile?['defaultInterviewDelayHr'] == null
          ? '48'
          : '${widget.profile?['defaultInterviewDelayHr']}');
  String? _logoDataUrl;
  bool _loading = false;
  String? _error;

  bool get _needsStaff => _recruiterType == 'DEDICATED_RH' || _recruiterType == 'DELEGATED';

  // ── Auto-remplissage nom / email depuis le staff sélectionné (miroir web
  //    handleStaffChange L138-149) ──
  void _onStaffChanged(String? staffId) {
    setState(() {
      _staffId = staffId;
      final HrStaff? staff =
          widget.staff.where((HrStaff s) => s.id == staffId).firstOrNull;
      if (staff != null) {
        if (_name.text.trim().isEmpty && staff.fullName.isNotEmpty) {
          _name.text = staff.fullName;
        }
        if (_email.text.trim().isEmpty &&
            (staff.email ?? '').isNotEmpty) {
          _email.text = staff.email!;
        }
        if (_function.text.trim().isEmpty &&
            (staff.position ?? '').isNotEmpty) {
          _function.text = staff.position!;
        }
      }
    });
  }

  // ── Logo de signature (galerie → data URL compressée) ──
  Future<void> _pickLogo() async {
    try {
      final XFile? file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 500,
        imageQuality: 80,
      );
      if (file == null) return;
      final List<int> bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() => _logoDataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}');
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Impossible de lire l\u2019image sélectionnée.', error: true);
      }
    }
  }

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty || _email.text.trim().isEmpty) {
      setState(() => _error = 'Le nom et l\u2019e-mail du recruteur sont obligatoires.');
      return;
    }
    if (_needsStaff && (_staffId == null || _staffId!.isEmpty)) {
      setState(() => _error =
          'Sélectionnez le membre du personnel qui agit comme recruteur.');
      return;
    }
    final int? delayHr = int.tryParse(_interviewDelay.text.trim());
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'recruiterType': _recruiterType,
        if (_needsStaff) 'staffId': _staffId,
        'fullName': _name.text.trim(),
        'functionLabel':
            _function.text.trim().isEmpty ? null : _function.text.trim(),
        'email': _email.text.trim(),
        'phone': _phone.text.trim().isEmpty ? null : _phone.text.trim(),
        // ⭐ Signature des emails (textarea — footer des emails candidats).
        'signatureText':
            _signatureText.text.trim().isEmpty ? null : _signatureText.text.trim(),
        // ⭐ Logo de signature (image sélectionnée — conservée si inchangée).
        'signatureLogoUrl': _logoDataUrl ??
            (('${widget.profile?['signatureLogoUrl'] ?? ''}').isEmpty
                ? null
                : widget.profile?['signatureLogoUrl']),
        'defaultInterviewFormat': _interviewFormat,
        'defaultInterviewDelayHr': delayHr ?? 48,
        'isActive': true,
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de l\u2019enregistrement du profil.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final String currentLogo =
        _logoDataUrl ?? '${widget.profile?['signatureLogoUrl'] ?? ''}';
    return HrSheetShell(
      title: 'Profil recruteur',
      subtitle: 'Identité utilisée dans les e-mails envoyés aux candidats',
      submitLabel: 'Enregistrer le profil',
      submitIcon: Icons.badge_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrSelectField(
          label: 'Type de recruteur',
          value: _recruiterType,
          options: const <(String, String)>[
            ('PROMOTER', 'Promoteur'),
            ('DEDICATED_RH', 'RH dédié'),
            ('DELEGATED', 'Délégataire (membre du staff)'),
          ],
          onChanged: (String? v) => setState(() => _recruiterType = v ?? 'PROMOTER'),
        ),
        if (_needsStaff)
          HrSelectField(
            label: 'Membre du personnel',
            value: _staffId,
            options: widget.staff
                .map((HrStaff s) => (
                      s.id,
                      '${s.fullName.isEmpty ? 'Collaborateur' : s.fullName}'
                      '${(s.position ?? '').isNotEmpty ? ' (${s.position})' : ''}'
                      '${(s.email ?? '').isNotEmpty ? ' — ${s.email}' : ''}'
                    ))
                .toList(),
            onChanged: _onStaffChanged,
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'Le promoteur gère lui-même le recrutement — aucun membre du '
              'personnel à désigner.',
              style: TextStyle(
                fontSize: 10,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500.withValues(alpha: 0.85),
              ),
            ),
          ),
        HrField(label: 'Nom du recruteur', controller: _name),
        HrField(label: 'Fonction', controller: _function, hint: 'Ex. : Directrice des ressources humaines'),
        HrField(label: 'E-mail', controller: _email, keyboardType: TextInputType.emailAddress),
        HrField(label: 'Téléphone', controller: _phone, keyboardType: TextInputType.phone),
        // ── Signature des emails (miroir web textarea L376-391) ──
        HrField(
          label: 'Signature des emails',
          controller: _signatureText,
          maxLines: 4,
          hint: 'Ex. :\nJean Dupont\nPromoteur / Fondateur\nMon École',
        ),
        Padding(
          padding: const EdgeInsets.only(top: 0, bottom: 12),
          child: Text(
            'Affichée dans le footer des emails envoyés aux candidats '
            '(invitations d\u2019entretien, notifications).',
            style: TextStyle(
              fontSize: 9.5,
              color: HelmPalette.graphite500.withValues(alpha: 0.85),
              height: 1.4,
            ),
          ),
        ),
        // ── Logo de signature (image sélectionnée → signatureLogoUrl) ──
        Text(
          'LOGO DE SIGNATURE',
          style: const TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
            color: HelmPalette.graphite500,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Container(
              height: 44,
              width: 72,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: currentLogo.isNotEmpty
                  ? (currentLogo.startsWith('data:image')
                      ? _LogoImage(dataUrl: currentLogo)
                      : Image.network(currentLogo,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => const Icon(
                              Icons.image_outlined,
                              size: 16,
                              color: HelmPalette.graphite500)))
                  : const Icon(Icons.image_outlined,
                      size: 16, color: HelmPalette.borderInput),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  HrActionChip(
                    label: currentLogo.isEmpty ? 'Choisir un logo' : 'Changer',
                    icon: Icons.upload_file,
                    onTap: _pickLogo,
                  ),
                  if (currentLogo.isNotEmpty)
                    HrActionChip(
                      label: 'Retirer',
                      icon: Icons.delete_outline,
                      danger: true,
                      onTap: () => setState(() {
                        _logoDataUrl = '';
                      }),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        // ── Préférences d'entretien (miroir web L393-422) ──
        HrSelectField(
          label: 'Format d\u2019entretien par défaut',
          value: _interviewFormat,
          options: const <(String, String)>[
            ('Visioconférence', 'Visioconférence'),
            ('Présentiel', 'Présentiel'),
            ('Téléphone', 'Téléphone'),
          ],
          onChanged: (String? v) => setState(() => _interviewFormat = v ?? 'Visioconférence'),
        ),
        HrField(
          label: 'Délai min. candidature → entretien (heures)',
          controller: _interviewDelay,
          keyboardType: TextInputType.number,
        ),
      ],
    );
  }
}

// ── Extension locale : premier élément ou null (aucune dépendance externe). ──
extension _FirstOrNullExt<T> on Iterable<T> {
  T? get firstOrNull {
    final Iterator<T> it = iterator;
    if (it.moveNext()) return it.current;
    return null;
  }
}
