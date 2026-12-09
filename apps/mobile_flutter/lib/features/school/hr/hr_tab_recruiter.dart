import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Recruteur » (RecruiterSettingsWorkspace web).
//   • GET /hr/recruitment/recruiter-profile?tenantId=
//   • PUT /hr/recruitment/recruiter-profile — identité du recruteur
//     (promoteur / RH dédié / délégataire), contacts et signature —
//     personnalisent les e-mails envoyés aux candidats.
// ═══════════════════════════════════════════════════════════════════════════

class HrRecruiterTab extends ConsumerStatefulWidget {
  const HrRecruiterTab({super.key});

  @override
  ConsumerState<HrRecruiterTab> createState() => _HrRecruiterTabState();
}

class _HrRecruiterTabState extends ConsumerState<HrRecruiterTab> {
  HrRepository? _repo;
  bool _loading = true;
  Map<String, dynamic>? _profile;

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
      final Map<String, dynamic>? profile =
          await _repo!.recruiterProfile(tenantId);
      if (!mounted) return;
      setState(() {
        _profile = profile;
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
        onSubmit: (Map<String, dynamic> payload) async {
          await _repo!.updateRecruiterProfile(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Profil recruteur enregistré.');
          _load();
        },
      ),
    );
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
        ((_profile!['recruiterName'] ?? _profile!['name']) != null ||
            (_profile!['email'] ?? _profile!['contactEmail']) != null);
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
                            '${_profile!['recruiterName'] ?? _profile!['name'] ?? '—'}',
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
                              (_profile!['signatureDataUrl'] ??
                                          _profile!['signatureUrl']) !=
                                      null
                                  ? 'Signature du recruteur enregistrée — '
                                      'apposée sur les e-mails candidats'
                                  : 'Aucune signature — à configurer sur le web',
                              style: const TextStyle(
                                  fontSize: 10,
                                  color: HelmPalette.graphite500),
                            ),
                          ),
                        ],
                      ),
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
          const SizedBox(height: 14),
          const HrEmptyState(
            message:
                'La signature manuscrite (dessin) se configure depuis le web '
                '(RH > Recruteur) — ici vous gérez l\u2019identité et les contacts.',
            icon: Icons.info_outline,
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « profil recruteur » (UpsertRecruiterProfileDto).
// ─────────────────────────────────────────────────────────────────────────────
class _RecruiterFormSheet extends StatefulWidget {
  const _RecruiterFormSheet({required this.profile, required this.onSubmit});

  final Map<String, dynamic>? profile;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_RecruiterFormSheet> createState() => _RecruiterFormSheetState();
}

class _RecruiterFormSheetState extends State<_RecruiterFormSheet> {
  late final TextEditingController _name = TextEditingController(
      text: '${widget.profile?['recruiterName'] ?? widget.profile?['name'] ?? ''}');
  late final TextEditingController _function = TextEditingController(
      text: '${widget.profile?['function'] ?? widget.profile?['position'] ?? widget.profile?['functionLabel'] ?? ''}');
  late final TextEditingController _email = TextEditingController(
      text: '${widget.profile?['email'] ?? widget.profile?['contactEmail'] ?? ''}');
  late final TextEditingController _phone = TextEditingController(
      text: '${widget.profile?['phone'] ?? widget.profile?['contactPhone'] ?? ''}');
  late String _recruiterType = '${widget.profile?['recruiterType'] ?? 'PROMOTER'}';
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty || _email.text.trim().isEmpty) {
      setState(() => _error = 'Le nom et l\u2019e-mail du recruteur sont obligatoires.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'recruiterType': _recruiterType,
        'fullName': _name.text.trim(),
        'functionLabel':
            _function.text.trim().isEmpty ? null : _function.text.trim(),
        'email': _email.text.trim(),
        'phone': _phone.text.trim().isEmpty ? null : _phone.text.trim(),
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
            ('DELEGATED', 'Délégataire'),
          ],
          onChanged: (String? v) => setState(() => _recruiterType = v ?? 'PROMOTER'),
        ),
        HrField(label: 'Nom du recruteur', controller: _name),
        HrField(label: 'Fonction', controller: _function, hint: 'Ex. : Directrice des ressources humaines'),
        HrField(label: 'E-mail', controller: _email, keyboardType: TextInputType.emailAddress),
        HrField(label: 'Téléphone', controller: _phone, keyboardType: TextInputType.phone),
      ],
    );
  }
}
