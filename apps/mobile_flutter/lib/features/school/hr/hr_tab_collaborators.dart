import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';
import 'hr_staff_list_pdf.dart' show buildHrStaffListPdf;

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Collaborateurs » (CollaboratorsWorkspace web).
//   • GET    /hr/staff                       — annuaire (+ contrat actif)
//   • POST   /hr/staff                       — nouveau collaborateur
//   • PUT    /hr/staff/:id                   — édition de la fiche
//   • DELETE /hr/staff/:id                   — archivage (comme le web)
//   • POST   /hr/staff/:id/terminate         — débauchage tracé
//   • POST   /hr/staff/:id/reactivate        — réactivation
//   • POST   /hr/staff/:id/generate-credentials
//   • POST   /hr/staff/:id/upload-photo
//   • POST   /hr/staff/:id/termination/generate-pdf?type=…  (4 documents)
//   • POST   /hr/contracts + PUT /hr/contracts/:id/terminate + GET …/:id/pdf
//   • Export « Liste du personnel (PDF) » — natif package:pdf
// ═══════════════════════════════════════════════════════════════════════════

class HrCollaboratorsTab extends ConsumerStatefulWidget {
  const HrCollaboratorsTab({super.key});

  @override
  ConsumerState<HrCollaboratorsTab> createState() => _HrCollaboratorsTabState();
}

class _HrCollaboratorsTabState extends ConsumerState<HrCollaboratorsTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<HrStaff> _staff = const <HrStaff>[];
  String _query = '';
  String? _statusFilter; // null = tous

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
      final List<HrStaff> staff = await _repo!.staff(tenantId);
      if (!mounted) return;
      setState(() {
        _staff = staff;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<HrStaff> get _filtered {
    Iterable<HrStaff> out = _staff;
    if (_statusFilter != null) {
      out = out.where((HrStaff s) => s.status == _statusFilter);
    }
    if (_query.trim().isNotEmpty) {
      final String q = _query.trim().toLowerCase();
      out = out.where((HrStaff s) =>
          s.fullName.toLowerCase().contains(q) ||
          (s.position ?? '').toLowerCase().contains(q) ||
          (s.employeeNumber ?? '').toLowerCase().contains(q) ||
          (s.department ?? '').toLowerCase().contains(q));
    }
    return out.toList();
  }

  // ── Export « Liste du personnel (PDF) » — natif package:pdf ──
  Future<void> _exportStaffListPdf() async {
    if (_staff.isEmpty) {
      hrToast(context, 'Aucun collaborateur à exporter.', error: true);
      return;
    }
    final String schoolName =
        ref.read(authControllerProvider).tenant?.name ?? 'Établissement';
    final String yearLabel =
        ref.read(authControllerProvider).tenant?.academicYearName ?? 'en cours';
    final List<HrStaff> snapshot = List<HrStaff>.of(_filtered);
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'Liste du personnel partagée.',
      () async {
        final Uint8List bytes = await buildHrStaffListPdf(
            schoolName: schoolName, yearLabel: yearLabel, staff: snapshot);
        return ExportService.shareBytes(
          bytes: bytes,
          fileName: 'liste-personnel-${DateTime.now().toIso8601String().substring(0, 10)}.pdf',
          text: 'Liste du personnel — $schoolName (Academia Helm)',
        );
      },
    );
  }

  // ── Actions CRUD ──
  Future<void> _openCreateSheet() async {
    await hrShowSheet(
      context,
      builder: (_) => _StaffFormSheet(
        yearId: hrAcademicYearId(ref),
        onSubmit: (Map<String, dynamic> payload) async {
          await _repo!.createStaff(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Collaborateur créé avec succès.');
          _load();
        },
      ),
    );
  }

  Future<void> _openDetail(HrStaff staff) async {
    await hrShowSheet(
      context,
      builder: (_) => _StaffDetailSheet(
        staff: staff,
        repo: _repo!,
        tenantId: hrTenantId(ref) ?? '',
        yearId: hrAcademicYearId(ref),
        onChanged: () {
          _load();
          Navigator.of(context).pop();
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
          for (int i = 0; i < 7; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final List<HrStaff> filtered = _filtered;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HrSectionHeader(
            title: 'Annuaire du personnel',
            trailing: Text(
              '${filtered.length}/${_staff.length}',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),

          // ── Actions CRUD + export ──
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: GradientButton(
                    label: 'Nouveau collaborateur',
                    icon: Icons.person_add_alt_1,
                    height: 44,
                    onPressed: _openCreateSheet,
                  ),
                ),
                const SizedBox(width: 8),
                _OutlinedAction(
                  label: 'Exporter la liste (PDF)',
                  icon: Icons.picture_as_pdf_outlined,
                  onTap: _exportStaffListPdf,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── Recherche ──
          TextField(
            onChanged: (String v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'Rechercher un collaborateur, un poste, un matricule…',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: HelmPalette.borderLight),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: HelmPalette.borderLight),
              ),
            ),
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 10),

          // ── Filtre statut ──
          HrFilterRow(
            label: 'STATUT',
            selectedId: _statusFilter,
            onSelect: (String id) =>
                setState(() => _statusFilter = id.isEmpty ? null : id),
            options: const <(String, String)>[
              ('', 'Tous'),
              ('ACTIVE', 'Actifs'),
              ('PENDING_SIGNATURE', 'À signer'),
              ('SUSPENDED', 'Suspendus'),
              ('TERMINATED', 'Sortis'),
            ],
          ),
          const SizedBox(height: 6),

          if (filtered.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun collaborateur trouvé — appuyez sur « Nouveau collaborateur » '
                  'pour créer le premier dossier du personnel.',
              icon: Icons.people_outline,
            )
          else
            for (int i = 0; i < filtered.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _StaffTile(
                  filtered[i],
                  onOpen: () => _openDetail(filtered[i]),
                ),
              ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bouton contour (export / actions secondaires).
// ─────────────────────────────────────────────────────────────────────────────
class _OutlinedAction extends StatelessWidget {
  const _OutlinedAction({required this.label, required this.icon, required this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 16, color: HelmPalette.navySite),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navySite,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile collaborateur (tap → fiche détail).
// ─────────────────────────────────────────────────────────────────────────────
class _StaffTile extends StatelessWidget {
  const _StaffTile(this.staff, {required this.onOpen});

  final HrStaff staff;
  final VoidCallback onOpen;

  IconData get _roleIcon {
    switch (staff.roleType.toUpperCase()) {
      case 'TEACHER':
        return Icons.school_outlined;
      case 'ADMIN':
      case 'ADMINISTRATIF':
        return Icons.badge_outlined;
      case 'SUPPORT':
        return Icons.cleaning_services_outlined;
      default:
        return Icons.person_outline;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, ({String label, Color bg, Color fg})> badges =
        kStaffStatusBadges;
    final ({String label, Color bg, Color fg}) b =
        badges[staff.status] ??
            (label: staff.status, bg: kPayrollStatusBadges['DRAFT']!.bg, fg: kPayrollStatusBadges['DRAFT']!.fg);
    return GestureDetector(
      onTap: onOpen,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: HelmPalette.navySite.withValues(alpha: 0.07),
                shape: BoxShape.circle,
              ),
              child: Icon(_roleIcon, size: 16, color: HelmPalette.navySite),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    staff.fullName.isEmpty ? 'Collaborateur' : staff.fullName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                  Text(
                    [
                      staff.position,
                      staff.department,
                      staff.employeeNumber,
                    ].where((String? v) => v != null && v.isNotEmpty).join(' · '),
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (staff.statutContractuel != null &&
                      staff.statutContractuel!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'Statut : ${kStatutContractuelLabels[staff.statutContractuel] ?? staff.statutContractuel}',
                        style: TextStyle(
                          fontSize: 9,
                          color: HelmPalette.graphite500.withValues(alpha: 0.9),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            HrStatusBadge(label: b.label, bg: b.bg, fg: b.fg),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille de création / édition d'un collaborateur (champs essentiels).
// ─────────────────────────────────────────────────────────────────────────────
class _StaffFormSheet extends StatefulWidget {
  const _StaffFormSheet({
    required this.onSubmit,
    this.staff,
    this.yearId,
  });

  final HrStaff? staff;
  final String? yearId;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_StaffFormSheet> createState() => _StaffFormSheetState();
}

class _StaffFormSheetState extends State<_StaffFormSheet> {
  late final TextEditingController _firstName =
      TextEditingController(text: widget.staff?.firstName ?? '');
  late final TextEditingController _lastName =
      TextEditingController(text: widget.staff?.lastName ?? '');
  late final TextEditingController _email =
      TextEditingController(text: widget.staff?.email ?? '');
  late final TextEditingController _phone =
      TextEditingController(text: widget.staff?.phone ?? '');
  late final TextEditingController _position =
      TextEditingController(text: widget.staff?.position ?? '');
  late final TextEditingController _department =
      TextEditingController(text: widget.staff?.department ?? '');
  late final TextEditingController _hireDate =
      TextEditingController(text: widget.staff?.hireDate?.substring(0, 10) ?? '');
  late final TextEditingController _salary = TextEditingController(
      text: widget.staff?.salary == null ? '' : '${widget.staff!.salary!.round()}');
  /// Valeurs initiales — `late` obligatoire pour lire [widget] dans les
  /// initialiseurs. Repli sur une option valide du catalogue si la fiche
  /// porte une valeur hors liste (ex. catégorie PROMOTEUR auto-créée côté
  /// serveur) : le payload reste conforme au DTO backend (@IsIn).
  static String _pickInitial(
      List<(String, String)> options, String? value, String fallback) =>
      options.any(((String, String) o) => o.$1 == value) ? value! : fallback;

  late String _roleType = _pickInitial(_roleOptions, widget.staff?.roleType, 'TEACHER');
  late String _contractType =
      _pickInitial(_contractOptions, widget.staff?.contractType, 'CDI');
  late String? _statutContractuel = widget.staff?.statutContractuel;
  bool _loading = false;
  String? _error;

  static const List<(String, String)> _roleOptions = <(String, String)>[
    ('TEACHER', 'Enseignant'),
    ('ADMIN', 'Administratif'),
    ('SUPPORT', 'Personnel d\'appui'),
    ('DIRECTOR', 'Direction'),
    ('OTHER', 'Autre'),
  ];

  static const List<(String, String)> _contractOptions = <(String, String)>[
    ('CDI', 'CDI'),
    ('CDD', 'CDD'),
    ('VACATAIRE', 'Vacataire'),
    ('STAGE', 'Stage'),
    ('CONSULTANT', 'Consultant'),
    ('PRESTATION', 'Prestation de service'),
  ];

  Future<void> _submit() async {
    if (_firstName.text.trim().isEmpty || _lastName.text.trim().isEmpty) {
      setState(() => _error = 'Le prénom et le nom sont obligatoires.');
      return;
    }
    final num? salary =
        num.tryParse(_salary.text.replaceAll(RegExp(r'[\s,]'), ''));
    setState(() {
      _loading = true;
      _error = null;
    });
    final Map<String, dynamic> payload = <String, dynamic>{
      'firstName': _firstName.text.trim(),
      'lastName': _lastName.text.trim(),
      'email': _email.text.trim().isEmpty ? null : _email.text.trim(),
      'phone': _phone.text.trim().isEmpty ? null : _phone.text.trim(),
      'position': _position.text.trim().isEmpty ? null : _position.text.trim(),
      'department': _department.text.trim().isEmpty ? null : _department.text.trim(),
      'roleType': _roleType,
      'contractType': _contractType,
      'hireDate': _hireDate.text.trim().isEmpty ? null : _hireDate.text.trim(),
      'salary': salary,
      if (widget.staff == null) 'statutContractuel': _statutContractuel,
    };
    if (widget.staff == null) payload['status'] = 'ACTIVE';
    try {
      await widget.onSubmit(payload);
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
          _error = 'Erreur lors de l\'enregistrement. Réessayez.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: widget.staff == null ? 'Nouveau collaborateur' : 'Modifier la fiche',
      subtitle: widget.staff == null
          ? 'Dossier du personnel — champs essentiels (le reste se complète sur le web)'
          : '${widget.staff!.fullName} · ${widget.staff!.employeeNumber ?? 'sans matricule'}',
      submitLabel: widget.staff == null ? 'Créer le collaborateur' : 'Enregistrer les modifications',
      submitIcon: widget.staff == null ? Icons.person_add_alt_1 : Icons.save_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _error!,
              style: const TextStyle(
                  fontSize: 11.5,
                  color: HelmPalette.crimson600,
                  fontWeight: FontWeight.w700),
            ),
          ),
        Row(
          children: <Widget>[
            Expanded(child: HrField(label: 'Prénom', controller: _firstName)),
            const SizedBox(width: 10),
            Expanded(child: HrField(label: 'Nom', controller: _lastName)),
          ],
        ),
        HrField(label: 'E-mail professionnel', controller: _email, keyboardType: TextInputType.emailAddress),
        HrField(label: 'Téléphone', controller: _phone, keyboardType: TextInputType.phone),
        HrField(label: 'Poste', controller: _position, hint: 'Ex. : Enseignant CM2'),
        HrField(label: 'Département', controller: _department, hint: 'Ex. : Primaire'),
        HrSelectField(
          label: 'Catégorie',
          value: _roleType,
          options: _roleOptions,
          onChanged: (String? v) => setState(() => _roleType = v ?? 'TEACHER'),
        ),
        HrSelectField(
          label: 'Type de contrat',
          value: _contractType,
          options: _contractOptions,
          onChanged: (String? v) => setState(() => _contractType = v ?? 'CDI'),
        ),
        HrDateField(label: 'Date d\'embauche', controller: _hireDate),
        HrField(label: 'Salaire mensuel (FCFA)', controller: _salary, keyboardType: TextInputType.number),
        if (widget.staff == null)
          HrSelectField(
            label: 'Statut contractuel (RH Bénin)',
            value: _statutContractuel,
            options: const <(String, String)>[
              ('SALARIE_DECLARE', 'Salarié déclaré'),
              ('SALARIE_NON_DECLARE', 'Salarié non déclaré'),
              ('PRESTATAIRE_SERVICE', 'Prestataire de service'),
            ],
            onChanged: (String? v) => setState(() => _statutContractuel = v),
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Fiche détail — infos + contrats + actions (édition, photo, contrats,
// identifiants, débauchage, réactivation, documents de rupture).
// ─────────────────────────────────────────────────────────────────────────────
class _StaffDetailSheet extends ConsumerStatefulWidget {
  const _StaffDetailSheet({
    required this.staff,
    required this.repo,
    required this.tenantId,
    required this.yearId,
    required this.onChanged,
  });

  final HrStaff staff;
  final HrRepository repo;
  final String tenantId;
  final String? yearId;
  final VoidCallback onChanged;

  @override
  ConsumerState<_StaffDetailSheet> createState() => _StaffDetailSheetState();
}

class _StaffDetailSheetState extends ConsumerState<_StaffDetailSheet> {
  final ImagePicker _picker = ImagePicker();
  bool _busy = false;

  bool get _isTerminated =>
      widget.staff.status.toUpperCase() == 'TERMINATED' ||
      (widget.staff.terminationType ?? '').isNotEmpty;

  void _setBusy(bool v) {
    if (mounted) setState(() => _busy = v);
  }

  void _fail(Object e) {
    if (mounted) {
      hrToast(context,
          e is ApiException ? e.message : 'L\'opération a échoué. Réessayez.',
          error: true);
    }
  }

  // ── Édition ──
  Future<void> _edit() async {
    await hrShowSheet(
      context,
      builder: (_) => _StaffFormSheet(
        staff: widget.staff,
        yearId: widget.yearId,
        onSubmit: (Map<String, dynamic> payload) async {
          await widget.repo.updateStaff(widget.staff.id, payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Fiche mise à jour.');
          widget.onChanged();
        },
      ),
    );
  }

  // ── Photo (galerie → JPEG compressé → data URL) ──
  Future<void> _pickPhoto() async {
    try {
      final XFile? file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 600,
        imageQuality: 80,
      );
      if (file == null) return;
      _setBusy(true);
      final List<int> bytes = await file.readAsBytes();
      final String dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      await widget.repo.uploadStaffPhoto(widget.staff.id, dataUrl);
      if (mounted) hrToast(context, 'Photo enregistrée.');
    } on ApiException catch (e) {
      if (mounted) {
        hrToast(context, e.message, error: true);
      }
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Impossible d\'accéder à la galerie. Réessayez.', error: true);
      }
    } finally {
      _setBusy(false);
    }
  }

  // ── Contact e-mail (mailto: — application e-mail externe) ──
  Future<void> _contactEmail() async {
    final String email = (widget.staff.email ?? '').trim();
    if (email.isEmpty) {
      hrToast(context, 'Aucune adresse e-mail', error: true);
      return;
    }
    final Uri uri = Uri(
      scheme: 'mailto',
      path: email,
      queryParameters: <String, String>{
        'subject': 'RH — ${widget.staff.fullName}',
      },
    );
    try {
      if (!await canLaunchUrl(uri)) {
        if (mounted) {
          hrToast(context, 'Aucune application e-mail disponible.', error: true);
        }
        return;
      }
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Impossible d\'ouvrir l\'application e-mail.',
            error: true);
      }
    }
  }

  // ── Identifiants de connexion ──
  Future<void> _generateCredentials() async {
    final bool ok = await hrConfirm(
      context,
      title: 'Générer les identifiants',
      message: 'Un compte de connexion (e-mail + mot de passe) sera créé pour '
          '${widget.staff.fullName} et les identifiants envoyés par e-mail.',
      confirmLabel: 'Générer',
    );
    if (!ok) return;
    _setBusy(true);
    try {
      await widget.repo.generateCredentials(widget.staff.id);
      if (mounted) hrToast(context, 'Identifiants générés et envoyés par e-mail.');
    } on ApiException catch (e) {
      _fail(e);
    } finally {
      _setBusy(false);
    }
  }

  // ── Contrat : création ──
  Future<void> _createContract() async {
    await hrShowSheet(
      context,
      builder: (_) => _ContractFormSheet(
        staff: widget.staff,
        yearId: widget.yearId,
        onSubmit: (Map<String, dynamic> payload) async {
          await widget.repo.createContract(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Contrat créé.');
          widget.onChanged();
        },
      ),
    );
  }

  // ── Contrat : résiliation ──
  Future<void> _terminateContract() async {
    await hrShowSheet(
      context,
      builder: (_) => _ContractTerminateSheet(
        contractId: widget.staff.contractId!,
        onSubmit: (String reason, String? date, String? type) async {
          await widget.repo.terminateContract(
            widget.staff.contractId!,
            reason: reason,
            terminatedAt: date,
            terminationType: type,
          );
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Contrat résilié.');
          widget.onChanged();
        },
      ),
    );
  }

  // ── Contrat : PDF ──
  Future<void> _contractPdf() async {
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'Contrat partagé.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/hr/contracts/${widget.staff.contractId}/pdf',
        query: <String, dynamic>{'tenantId': widget.tenantId},
        fallbackFileName: 'contrat-${widget.staff.fullName.replaceAll(' ', '_')}.pdf',
        shareText: 'Contrat de ${widget.staff.fullName} (Academia Helm)',
      ),
    );
  }

  // ── Débauchage tracé (POST staff/:id/terminate) ──
  Future<void> _terminateStaff() async {
    await hrShowSheet(
      context,
      builder: (_) => _TerminateStaffSheet(
        onSubmit: (Map<String, dynamic> body) async {
          await widget.repo.terminateStaff(widget.staff.id, body);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Sortie du personnel enregistrée.');
          widget.onChanged();
        },
      ),
    );
  }

  // ── Réactivation ──
  Future<void> _reactivate() async {
    final bool ok = await hrConfirm(
      context,
      title: 'Réactiver le collaborateur',
      message: '${widget.staff.fullName} redeviendra actif dans l\'effectif.',
      confirmLabel: 'Réactiver',
    );
    if (!ok) return;
    _setBusy(true);
    try {
      await widget.repo.reactivateStaff(widget.staff.id);
      if (mounted) hrToast(context, 'Collaborateur réactivé.');
      widget.onChanged();
    } on ApiException catch (e) {
      _fail(e);
      _setBusy(false);
    }
  }

  // ── Archivage (DELETE soft — comme le web) ──
  Future<void> _archive() async {
    final bool ok = await hrConfirm(
      context,
      title: 'Désactiver ce dossier',
      message: '${widget.staff.fullName} sera archivé (statut inactif). '
          'L\'historique de paie et les contrats sont conservés.',
      confirmLabel: 'Désactiver',
      danger: true,
    );
    if (!ok) return;
    _setBusy(true);
    try {
      await widget.repo.archiveStaff(widget.staff.id);
      if (mounted) hrToast(context, 'Dossier archivé.');
      widget.onChanged();
    } on ApiException catch (e) {
      _fail(e);
      _setBusy(false);
    }
  }

  // ── Document de rupture (POST generate-pdf → PDF hébergé → partage) ──
  Future<void> _terminationPdf(String type) async {
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'Document partagé.',
      () async {
        final Uint8List? bytes = await widget.repo.terminationDocumentBytes(
          widget.tenantId,
          widget.staff.id,
          type: type,
        );
        if (bytes == null) return false;
        return ExportService.shareBytes(
          bytes: bytes,
          fileName: 'rupture-$type-${widget.staff.fullName.replaceAll(' ', '_')}.pdf',
          text: '${kTerminationDocLabels[type] ?? type} — ${widget.staff.fullName}',
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final HrStaff s = widget.staff;
    final ({String label, Color bg, Color fg}) badge = kStaffStatusBadges[s.status] ??
        (label: s.status, bg: kPayrollStatusBadges['DRAFT']!.bg, fg: kPayrollStatusBadges['DRAFT']!.fg);
    return HrSheetShell(
      title: s.fullName.isEmpty ? 'Collaborateur' : s.fullName,
      subtitle: [
        s.position,
        s.department,
        s.employeeNumber,
      ].where((String? v) => v != null && v.isNotEmpty).join(' · '),
      submitLabel: _busy ? 'Traitement…' : 'Fermer la fiche',
      submitIcon: Icons.check,
      loading: false,
      onSubmit: () => Navigator.of(context).pop(),
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            HrStatusBadge(label: badge.label, bg: badge.bg, fg: badge.fg),
            if (s.contractId != null && (s.contractStatus ?? '').isNotEmpty)
              hrBadge(kContractStatusBadges, s.contractStatus!.toUpperCase()),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              HrInfoRow(label: 'Poste', value: s.position ?? '—'),
              HrInfoRow(label: 'Département', value: s.department ?? '—'),
              HrInfoRow(label: 'Catégorie', value: kRoleTypeLabels[s.roleType] ?? s.roleType),
              HrInfoRow(label: 'E-mail', value: s.email ?? '—'),
              HrInfoRow(label: 'Téléphone', value: s.phone ?? '—'),
              HrInfoRow(label: 'Embauche', value: hrDate(s.hireDate)),
              HrInfoRow(label: 'Salaire', value: s.salary == null ? '—' : hrMoney(s.salary)),
              HrInfoRow(label: 'Statut C.', value: s.statutContractuel == null
                  ? '—'
                  : (kStatutContractuelLabels[s.statutContractuel!] ?? s.statutContractuel!)),
              if (s.contractId != null)
                HrInfoRow(label: 'Contrat', value: kContractTypeLabels[s.contractType] ?? (s.contractType ?? '—')),
            ],
          ),
        ),
        const SizedBox(height: 14),
        HrSectionHeader(title: 'Actions'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            HrActionChip(label: 'Modifier', icon: Icons.edit_outlined, onTap: _edit),
            HrActionChip(label: 'Photo', icon: Icons.add_a_photo_outlined, onTap: _pickPhoto),
            HrActionChip(
                label: 'Contacter par e-mail',
                icon: Icons.mail_outline,
                onTap: _contactEmail),
            if (s.contractId == null || s.contractStatus == 'TERMINATED')
              HrActionChip(label: 'Nouveau contrat', icon: Icons.work_outline, onTap: _createContract)
            else ...<Widget>[
              HrActionChip(label: 'PDF du contrat', icon: Icons.picture_as_pdf_outlined, onTap: _contractPdf),
              HrActionChip(
                  label: 'Résilier le contrat',
                  icon: Icons.link_off_outlined,
                  danger: true,
                  onTap: _terminateContract),
            ],
            HrActionChip(
                label: 'Générer identifiants',
                icon: Icons.key_outlined,
                onTap: _generateCredentials),
            if (!_isTerminated)
              HrActionChip(
                  label: 'Débaucher',
                  icon: Icons.exit_to_app_outlined,
                  danger: true,
                  onTap: _terminateStaff),
            if (!_isTerminated)
              HrActionChip(
                  label: 'Désactiver',
                  icon: Icons.archive_outlined,
                  danger: true,
                  onTap: _archive)
            else
              HrActionChip(
                  label: 'Réactiver',
                  icon: Icons.restore_outlined,
                  onTap: _reactivate),
          ],
        ),
        if (_isTerminated) ...<Widget>[
          const SizedBox(height: 14),
          HrSectionHeader(title: 'Documents de rupture'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final MapEntry<String, String> e in kTerminationDocLabels.entries)
                HrActionChip(
                  label: e.value,
                  icon: Icons.picture_as_pdf_outlined,
                  onTap: () => _terminationPdf(e.key),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « création de contrat » (CreateContractDto).
// ─────────────────────────────────────────────────────────────────────────────
class _ContractFormSheet extends StatefulWidget {
  const _ContractFormSheet({
    required this.staff,
    required this.yearId,
    required this.onSubmit,
  });

  final HrStaff staff;
  final String? yearId;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_ContractFormSheet> createState() => _ContractFormSheetState();
}

class _ContractFormSheetState extends State<_ContractFormSheet> {
  final TextEditingController _start = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  final TextEditingController _end = TextEditingController();
  late final TextEditingController _salary = TextEditingController(
      text: widget.staff.salary == null ? '' : '${widget.staff.salary!.round()}');
  String _type = 'CDI';
  String _paymentMode = 'BANK';
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_start.text.trim().isEmpty) {
      setState(() => _error = 'La date de début est obligatoire.');
      return;
    }
    final num? salary =
        num.tryParse(_salary.text.replaceAll(RegExp(r'[\s,]'), ''));
    if (salary == null || salary <= 0) {
      setState(() => _error = 'Indiquez le salaire de base du contrat.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'staffId': widget.staff.id,
        'contractType': _type,
        'startDate': _start.text.trim(),
        'endDate': _end.text.trim().isEmpty ? null : _end.text.trim(),
        'baseSalary': salary,
        'paymentMode': _paymentMode,
        'statutContractuel': widget.staff.statutContractuel,
        'status': 'PENDING',
        'academicYearId': widget.yearId,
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
          _error = 'Erreur lors de la création du contrat.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Nouveau contrat',
      subtitle: '${widget.staff.fullName} — le contrat devient actif après signature',
      submitLabel: 'Créer le contrat',
      submitIcon: Icons.work_outline,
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
          label: 'Type de contrat',
          value: _type,
          options: const <(String, String)>[
            ('CDI', 'CDI'),
            ('CDD', 'CDD'),
            ('VACATAIRE', 'Vacataire'),
            ('STAGE', 'Stage'),
            ('CONSULTANT', 'Consultant'),
            ('PRESTATION', 'Prestation de service'),
          ],
          onChanged: (String? v) => setState(() => _type = v ?? 'CDI'),
        ),
        HrDateField(label: 'Date de début', controller: _start),
        HrDateField(label: 'Date de fin (CDD)', controller: _end),
        HrField(label: 'Salaire de base (FCFA)', controller: _salary, keyboardType: TextInputType.number),
        HrSelectField(
          label: 'Mode de paiement',
          value: _paymentMode,
          options: const <(String, String)>[
            ('BANK', 'Virement bancaire'),
            ('CASH', 'Espèces'),
            ('MOBILE_MONEY', 'Mobile Money'),
          ],
          onChanged: (String? v) => setState(() => _paymentMode = v ?? 'BANK'),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « résiliation de contrat » (TerminateContractDto).
// ─────────────────────────────────────────────────────────────────────────────
class _ContractTerminateSheet extends StatefulWidget {
  const _ContractTerminateSheet({required this.contractId, required this.onSubmit});

  final String contractId;
  final Future<void> Function(String reason, String? date, String? type) onSubmit;

  @override
  State<_ContractTerminateSheet> createState() => _ContractTerminateSheetState();
}

class _ContractTerminateSheetState extends State<_ContractTerminateSheet> {
  final TextEditingController _reason = TextEditingController();
  final TextEditingController _date = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  String _type = 'END_OF_CONTRACT';
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_reason.text.trim().length < 5) {
      setState(() => _error = 'Indiquez le motif de la résiliation (min. 5 caractères).');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_reason.text.trim(), _date.text.trim(), _type);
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
          _error = 'Erreur lors de la résiliation.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Résilier le contrat',
      subtitle: 'La résiliation est tracée — le statut du collaborateur suit',
      submitLabel: 'Résilier',
      submitIcon: Icons.link_off_outlined,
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
          label: 'Type de résiliation',
          value: _type,
          options: const <(String, String)>[
            ('RESIGNATION', 'Démission'),
            ('DISMISSAL', 'Licenciement'),
            ('MUTUAL_AGREEMENT', 'Rupture conventionnelle'),
            ('END_OF_CONTRACT', 'Fin de contrat'),
            ('OTHER', 'Autre'),
          ],
          onChanged: (String? v) => setState(() => _type = v ?? 'END_OF_CONTRACT'),
        ),
        HrDateField(label: 'Date de résiliation', controller: _date),
        HrField(
          label: 'Motif',
          controller: _reason,
          maxLines: 3,
          hint: 'Ex. : fin de besoin pédagogique…',
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « débauchage » du collaborateur (POST staff/:id/terminate).
// ─────────────────────────────────────────────────────────────────────────────
class _TerminateStaffSheet extends StatefulWidget {
  const _TerminateStaffSheet({required this.onSubmit});

  final Future<void> Function(Map<String, dynamic> body) onSubmit;

  @override
  State<_TerminateStaffSheet> createState() => _TerminateStaffSheetState();
}

class _TerminateStaffSheetState extends State<_TerminateStaffSheet> {
  final TextEditingController _details = TextEditingController();
  final TextEditingController _date = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  String _type = 'END_OF_CONTRACT';
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'terminationType': _type,
        'terminationDetails': <String, dynamic>{'reason': _details.text.trim()},
        'lastWorkingDate': _date.text.trim(),
        'noticePeriodDays': 30,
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
          _error = 'Erreur lors de la sortie du personnel.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Débaucher le collaborateur',
      subtitle: 'Procédure tracée RH Bénin — motif et date de sortie',
      submitLabel: 'Confirmer la sortie',
      submitIcon: Icons.exit_to_app_outlined,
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
          label: 'Motif de sortie',
          value: _type,
          options: const <(String, String)>[
            ('RESIGNATION', 'Démission'),
            ('DISMISSAL', 'Licenciement'),
            ('MUTUAL_AGREEMENT', 'Rupture conventionnelle'),
            ('END_OF_CONTRACT', 'Fin de contrat'),
            ('OTHER', 'Autre'),
          ],
          onChanged: (String? v) => setState(() => _type = v ?? 'END_OF_CONTRACT'),
        ),
        HrDateField(label: 'Dernier jour travaillé', controller: _date),
        HrField(
          label: 'Détails',
          controller: _details,
          maxLines: 3,
          hint: 'Observations (facultatif)',
        ),
      ],
    );
  }
}
