import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Recruteur » (RecruiterSettingsWorkspace web).
//   • GET /hr/recruitment/recruiter-profile?tenantId=
//   Identité du recruteur (promoteur / RH dédié / délégataire), contacts et
//   signature — personnalisent les e-mails envoyés aux candidats.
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
                            '${_profile!['function'] ?? _profile!['position'] ?? '—'}',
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
                    'contacts et sa signature depuis le module RH > Recruteur '
                    'du web pour personnaliser les e-mails envoyés aux candidats.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: HelmPalette.graphite500,
                      height: 1.5,
                    ),
                  ),
          ),
          const SizedBox(height: 14),
          const HrEmptyState(
            message:
                'La modification du profil recruteur se fait depuis le web '
                '(RH > Recruteur) — cette vue reflète la configuration active.',
            icon: Icons.info_outline,
          ),
        ],
      ),
    );
  }
}
