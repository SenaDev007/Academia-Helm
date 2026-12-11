import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet Bulletins — sous-onglets « Critères d'envoi » et « Bulletins reçus »
// (répliques EXACTES des SendingCriteriaTab + ReceivedBulletinsTab web).
//
//   • Critères d'envoi : règles appliquées au clic « Envoyer aux parents » —
//     9 champs (bloquer si arriérés, % de paiement minimum, signatures,
//     envoi auto, notification, délai rappel, message personnalisé),
//     GET + PATCH /institutional-exams/bulletins/sending-criteria.
//   • Bulletins reçus (ENSEIGNANT uniquement) : bulletins distribués par
//     le directeur, signature manuscrite du titulaire (pad) + renvoi au
//     directeur — correction web 2026-12-12 répliquée : signature et renvoi
//     PAR CLASSE (une requête par classe reçue).
// ═══════════════════════════════════════════════════════════════════════════

/// Sous-onglet « Critères d'envoi » — miroir SendingCriteriaTab.
class ExamsSendingCriteriaView extends ConsumerStatefulWidget {
  const ExamsSendingCriteriaView({super.key});

  @override
  ConsumerState<ExamsSendingCriteriaView> createState() =>
      _ExamsSendingCriteriaViewState();
}

class _ExamsSendingCriteriaViewState
    extends ConsumerState<ExamsSendingCriteriaView> {
  ExamsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  bool _loadFailed = false;
  Map<String, dynamic> _criteria = <String, dynamic>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
    final Map<String, dynamic>? data = await _repo!.sendingCriteria();
    if (!mounted) return;
    setState(() {
      _criteria = data ?? <String, dynamic>{};
      _loading = false;
      _loadFailed = data == null;
    });
  }

  bool _b(String key) => _criteria[key] == true;
  int _n(String key) {
    final dynamic v = _criteria[key];
    return v is int ? v : (v is num ? v.toInt() : 0);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final bool ok = await _repo!.saveSendingCriteria(<String, dynamic>{
      'blockIfArrears': _b('blockIfArrears'),
      'minPaymentPercentage': _criteria['minPaymentPercentage'] is num
          ? _criteria['minPaymentPercentage']
          : 0,
      'allowDownloadByParents': _b('allowDownloadByParents'),
      'requireDirectorSignature': _b('requireDirectorSignature'),
      'requireTeacherSignature': _b('requireTeacherSignature'),
      'autoSendAfterTeacherSign': _b('autoSendAfterTeacherSign'),
      'notifyParentOnSend': _b('notifyParentOnSend'),
      'reminderDaysBeforeBlock': _n('reminderDaysBeforeBlock'),
      'customMessage': '${_criteria['customMessage'] ?? ''}',
    });
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Critères enregistrés — les règles d\u2019envoi des bulletins ont '
              'été mises à jour.'
          : 'Enregistrement impossible — vérifiez la connexion puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const CenterLoader(message: 'Chargement des critères…');
    }
    if (_loadFailed) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          ErrorPanel(
            message: 'Impossible de charger les critères.',
            onRetry: _load,
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(Icons.settings_outlined,
                      size: 18, color: Color(0xFF2563EB)),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      "Critères d'envoi des bulletins aux parents",
                      style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Configurez les règles qui déterminent quels élèves reçoivent '
                'leur bulletin et dans quelles conditions. Ces critères sont '
                'appliqués automatiquement lors du clic sur « Envoyer aux '
                'parents ».',
                style: TextStyle(
                    fontSize: 10.5, height: 1.4, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // ── Conditions financières ──
        _CriteriaCard(
          title: 'CONDITIONS FINANCIÈRES',
          children: <Widget>[
            _ToggleRow(
              label: 'Bloquer si arriérés de scolarité impayés',
              description:
                  'Les élèves dont le compte présente des arriérés ne recevront '
                  'pas leur bulletin.',
              value: _b('blockIfArrears'),
              onChanged: (bool v) =>
                  setState(() => _criteria['blockIfArrears'] = v),
            ),
            _PercentRow(
              label: 'Pourcentage minimum de paiement',
              description:
                  'Les élèves dont les frais réglés sont inférieurs à ce '
                  'pourcentage ne recevront pas leur bulletin.',
              value: _criteria['minPaymentPercentage'] is num
                  ? (_criteria['minPaymentPercentage'] as num).toDouble()
                  : 0,
              onChanged: (double v) =>
                  setState(() => _criteria['minPaymentPercentage'] = v.round()),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // ── Signatures & envoi ──
        _CriteriaCard(
          title: 'SIGNATURES & ENVOI',
          children: <Widget>[
            _ToggleRow(
              label: "Exiger la signature du Directeur",
              description:
                  'Le bulletin doit être signé par le directeur avant tout '
                  'envoi aux parents.',
              value: _b('requireDirectorSignature'),
              onChanged: (bool v) =>
                  setState(() => _criteria['requireDirectorSignature'] = v),
            ),
            _ToggleRow(
              label: "Exiger la signature de l'Enseignant",
              description:
                  'Le bulletin doit être signé par le titulaire avant tout '
                  'envoi aux parents.',
              value: _b('requireTeacherSignature'),
              onChanged: (bool v) =>
                  setState(() => _criteria['requireTeacherSignature'] = v),
            ),
            _ToggleRow(
              label:
                  "Envoi automatique après signature de l'enseignant",
              description:
                  "Dès que le titulaire signe, le bulletin part aux parents "
                  'sans action supplémentaire du directeur.',
              value: _b('autoSendAfterTeacherSign'),
              onChanged: (bool v) =>
                  setState(() => _criteria['autoSendAfterTeacherSign'] = v),
            ),
            _ToggleRow(
              label: 'Autoriser le téléchargement par les parents',
              description:
                  'Les parents peuvent télécharger le PDF du bulletin depuis '
                  'leur portail.',
              value: _b('allowDownloadByParents'),
              onChanged: (bool v) =>
                  setState(() => _criteria['allowDownloadByParents'] = v),
            ),
            _ToggleRow(
              label: 'Notifier les parents à l\u2019envoi',
              description:
                  'Les parents reçoivent une notification à chaque envoi de '
                  'bulletin.',
              value: _b('notifyParentOnSend'),
              onChanged: (bool v) =>
                  setState(() => _criteria['notifyParentOnSend'] = v),
            ),
            _NumberRow(
              label: 'Rappel avant blocage (jours)',
              description:
                  'Jours avant l\u2019envoi où les parents non en règle '
                  'reçoivent un rappel.',
              value: _n('reminderDaysBeforeBlock'),
              onChanged: (int v) =>
                  setState(() => _criteria['reminderDaysBeforeBlock'] = v),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // ── Message personnalisé ──
        _CriteriaCard(
          title: 'MESSAGE PERSONNALISÉ',
          children: <Widget>[
            TextField(
              maxLines: 4,
              controller: TextEditingController(
                  text: '${_criteria['customMessage'] ?? ''}'),
              onChanged: (String v) => _criteria['customMessage'] = v,
              decoration: InputDecoration(
                hintText:
                    'Message ajouté à la notification du bulletin (optionnel)…',
                isDense: true,
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // ── Enregistrer ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Material(
            color: _saving ? HelmPalette.borderInput : const Color(0xFF2563EB),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: _saving ? null : _save,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                height: 42,
                alignment: Alignment.center,
                child: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text(
                        'Enregistrer les critères',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Carte de section des critères.
class _CriteriaCard extends StatelessWidget {
  const _CriteriaCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.only(bottom: 6),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
            ),
            child: Text(
              title,
              style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.8,
                  color: Color(0xFF334155)),
            ),
          ),
          ...children,
        ],
      ),
    );
  }
}

/// Ligne à bascule (miroir ToggleRow web).
class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.label,
    required this.description,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(label,
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
                const SizedBox(height: 2),
                Text(description,
                    style: const TextStyle(
                        fontSize: 9.5, height: 1.35,
                        color: HelmPalette.graphite500)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Switch(
            value: value,
            onChanged: onChanged,
            activeColor: const Color(0xFF2563EB),
          ),
        ],
      ),
    );
  }
}

/// Ligne pourcentage (slider 0-100 — champ numérique web).
class _PercentRow extends StatelessWidget {
  const _PercentRow({
    required this.label,
    required this.description,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String description;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(label,
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: Text('${value.round()} %',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF2563EB))),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(description,
              style: const TextStyle(
                  fontSize: 9.5, height: 1.35, color: HelmPalette.graphite500)),
          Slider(
            value: value.clamp(0, 100),
            min: 0,
            max: 100,
            divisions: 100,
            activeColor: const Color(0xFF2563EB),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// Ligne numérique (miroir champ nombre web).
class _NumberRow extends StatelessWidget {
  const _NumberRow({
    required this.label,
    required this.description,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String description;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label,
              style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite900)),
          const SizedBox(height: 2),
          Text(description,
              style: const TextStyle(
                  fontSize: 9.5, height: 1.35, color: HelmPalette.graphite500)),
          const SizedBox(height: 6),
          SizedBox(
            width: 110,
            child: TextField(
              keyboardType: TextInputType.number,
              controller:
                  TextEditingController(text: value > 0 ? '$value' : ''),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                suffixText: 'j',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
              ),
              onChanged: (String v) {
                final int? n = int.tryParse(v.trim());
                if (n != null) onChanged(n);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// ─────────────────────────────────────────────────────────────────────────
/// Sous-onglet « Bulletins reçus » (ENSEIGNANT) — miroir ReceivedBulletinsTab.
/// ─────────────────────────────────────────────────────────────────────────
class ExamsReceivedBulletinsView extends ConsumerStatefulWidget {
  const ExamsReceivedBulletinsView({super.key, required this.year});

  final String year;

  @override
  ConsumerState<ExamsReceivedBulletinsView> createState() =>
      _ExamsReceivedBulletinsViewState();
}

class _ExamsReceivedBulletinsViewState
    extends ConsumerState<ExamsReceivedBulletinsView> {
  ExamsRepository? _repo;
  bool _loading = true;
  bool _actionLoading = false;
  List<ExamPeriod> _periods = <ExamPeriod>[];
  String? _periodId;
  List<Map<String, dynamic>> _bulletins = <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _loadPeriods();
  }

  Future<void> _loadPeriods() async {
    setState(() => _loading = true);
    _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
    final List<ExamPeriod> periods =
        widget.year.isNotEmpty ? await _repo!.periods(widget.year) : <ExamPeriod>[];
    if (!mounted) return;
    setState(() {
      _periods = periods;
      _periodId = periods.isNotEmpty ? periods.first.id : null;
    });
    await _loadBulletins();
  }

  Future<void> _loadBulletins() async {
    final String? periodId = _periodId;
    if (periodId == null || _repo == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    final List<Map<String, dynamic>> bulletins =
        await _repo!.teacherBulletins(periodId);
    if (!mounted) return;
    setState(() {
      _bulletins = bulletins;
      _loading = false;
    });
  }

  String _classIdOf(Map<String, dynamic> b) =>
      '${b['classId'] ?? (b['class'] is Map<String, dynamic> ? (b['class'] as Map<String, dynamic>)['id'] : '') ?? ''}';

  bool get _allSigned =>
      _bulletins.isNotEmpty &&
      _bulletins.every((Map<String, dynamic> b) => b['status'] == 'TEACHER_SIGNED');

  /// Signature de TOUS les bulletins reçus — PAR CLASSE (miroir du fix web
  /// 2026-12-12 : le premier bulletin ne représente pas toutes les classes).
  Future<void> _signAll(String signature) async {
    if (signature.isEmpty || _bulletins.isEmpty) return;
    setState(() => _actionLoading = true);
    final Set<String> classIds = _bulletins
        .map(_classIdOf)
        .where((String id) => id.isNotEmpty && id != 'null')
        .toSet();
    if (classIds.isEmpty) {
      setState(() => _actionLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Impossible de déterminer la classe'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    bool allOk = true;
    for (final String classId in classIds) {
      final bool ok = await _repo!
          .teacherSignBulletins(classId, _periodId!, signature);
      if (!ok) allOk = false;
    }
    if (!mounted) return;
    setState(() => _actionLoading = false);
    final int signedCount =
        _bulletins.where((Map<String, dynamic> b) => b['status'] != 'TEACHER_SIGNED').length;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(allOk
          ? 'Bulletins signés — $signedCount bulletin(s) signé(s) par '
              'l\u2019enseignant (${classIds.length} classe(s)).'
          : 'Signature impossible pour certaines classes — vérifiez la '
              'connexion puis réessayez.'),
      backgroundColor: allOk ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (allOk) await _loadBulletins();
  }

  /// Renvoi au directeur — PAR CLASSE (miroir du fix web 2026-12-12).
  Future<void> _returnAll() async {
    if (_bulletins.isEmpty) return;
    setState(() => _actionLoading = true);
    final Set<String> classIds = _bulletins
        .map(_classIdOf)
        .where((String id) => id.isNotEmpty && id != 'null')
        .toSet();
    bool allOk = true;
    for (final String classId in classIds) {
      final bool ok =
          await _repo!.teacherReturnBulletins(classId, _periodId!);
      if (!ok) allOk = false;
    }
    if (!mounted) return;
    setState(() => _actionLoading = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(allOk
          ? 'Bulletins renvoyés — les bulletins sont de retour chez le '
              'directeur.'
          : 'Renvoi impossible — vérifiez la connexion puis réessayez.'),
      backgroundColor: allOk ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (allOk) await _loadBulletins();
  }

  void _openSignPad() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => _SignaturePadSheet(
        onDone: (String dataUrl) {
          Navigator.of(ctx).pop();
          _signAll(dataUrl);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: FilterRow(
            label: 'Période',
            options: _periods,
            selectedId: _periodId,
            idOf: (dynamic p) => (p as ExamPeriod).id,
            labelOf: (dynamic p) => (p as ExamPeriod).name,
            onSelect: (String id) {
              setState(() => _periodId = id);
              _loadBulletins();
            },
          ),
        ),
        const SizedBox(height: 8),
        Expanded(child: _buildList()),
      ],
    );
  }

  Widget _buildList() {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          ShimmerBox(width: double.infinity, height: 70, radius: 14),
          SizedBox(height: 10),
          ShimmerBox(width: double.infinity, height: 70, radius: 14),
        ],
      );
    }
    if (_bulletins.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: const <Widget>[
          EmptyState(
            message:
                'Aucun bulletin reçu pour le moment — les bulletins envoyés '
                'par le directeur apparaîtront ici.',
            icon: Icons.mail_outline,
          ),
        ],
      );
    }
    return Column(
      children: <Widget>[
        // Barre d'actions (miroir web : Signer tous + Renvoyer)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Material(
                  color: !_allSigned
                      ? const Color(0xFF2563EB)
                      : const Color(0xFF94A3B8),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: _actionLoading || _allSigned ? null : _openSignPad,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      height: 38,
                      alignment: Alignment.center,
                      child: Text(
                        _allSigned
                            ? 'Tous signés ✓'
                            : _actionLoading
                                ? '…'
                                : 'Signer tous les bulletins',
                        style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Material(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: _actionLoading ? null : _returnAll,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      height: 38,
                      alignment: Alignment.center,
                      child: Text(
                        _actionLoading ? '…' : 'Renvoyer au directeur',
                        style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF475569)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadBulletins,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              itemCount: _bulletins.length,
              itemBuilder: (BuildContext context, int i) {
                final Map<String, dynamic> b = _bulletins[i];
                final String status = '${b['status'] ?? ''}';
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '${b['studentName'] ?? b['student']?['fullName'] ?? 'Élève'}',
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${b['className'] ?? b['class']?['name'] ?? 'Classe'}',
                              style: const TextStyle(
                                  fontSize: 10, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                      evalStatusBadge(status),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// ─────────────────────────────────────────────────────────────────────────
/// Feuille de signature manuscrite — pad tactile → PNG base64 (data URL)
/// (même usage que le modal de signature du web ReceivedBulletinsTab).
/// ─────────────────────────────────────────────────────────────────────────
class _SignaturePadSheet extends StatefulWidget {
  const _SignaturePadSheet({required this.onDone});

  final ValueChanged<String> onDone;

  @override
  State<_SignaturePadSheet> createState() => _SignaturePadSheetState();
}

class _SignaturePadSheetState extends State<_SignaturePadSheet> {
  final GlobalKey _canvasKey = GlobalKey();
  final List<List<Offset>> _strokes = <List<Offset>>[];
  List<Offset>? _current;
  bool _saving = false;

  Future<void> _exportAndSubmit() async {
    if (_strokes.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      final RenderRepaintBoundary boundary = _canvasKey.currentContext!
          .findRenderObject()! as RenderRepaintBoundary;
      final ui.Image image =
          await boundary.toImage(pixelRatio: 2.0);
      final ByteData? bytes =
          await image.toByteData(format: ui.ImageByteFormat.png);
      final Uint8List png = bytes!.buffer.asUint8List();
      final String dataUrl =
          'data:image/png;base64,${base64Encode(png)}';
      if (!mounted) return;
      widget.onDone(dataUrl);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Impossible d\u2019exporter la signature — réessayez.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Signature de l\u2019enseignant',
            style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900),
          ),
          const SizedBox(height: 4),
          const Text(
            'Dessinez votre signature dans le cadre puis validez — elle sera '
            'appliquée à tous les bulletins reçus.',
            style: TextStyle(
                fontSize: 10.5, height: 1.4, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 12),
          RepaintBoundary(
            key: _canvasKey,
            child: Container(
              height: 180,
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: HelmPalette.borderInput),
                borderRadius: BorderRadius.circular(12),
              ),
              child: GestureDetector(
                onPanStart: (DragStartDetails d) {
                  setState(() {
                    _current = <Offset>[d.localPosition];
                    _strokes.add(_current!);
                  });
                },
                onPanUpdate: (DragUpdateDetails d) {
                  setState(() => _current?.add(d.localPosition));
                },
                onPanEnd: (DragEndDetails d) {
                  setState(() => _current = null);
                },
                child: CustomPaint(
                  painter: _SignaturePainter(strokes: _strokes),
                  size: Size.infinite,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: Material(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: () => setState(() => _strokes.clear()),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      height: 38,
                      alignment: Alignment.center,
                      child: const Text(
                        'Effacer',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF475569)),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Material(
                  color: _strokes.isEmpty
                      ? HelmPalette.borderInput
                      : const Color(0xFF2563EB),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap:
                        _strokes.isEmpty || _saving ? null : _exportAndSubmit,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      height: 38,
                      alignment: Alignment.center,
                      child: _saving
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Text(
                              'Valider la signature',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white),
                            ),
                    ),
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

/// Peintre de signature (traits bleu nuit, style plume).
class _SignaturePainter extends CustomPainter {
  _SignaturePainter({required this.strokes});

  final List<List<Offset>> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = const Color(0xFF0F172A)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final List<Offset> stroke in strokes) {
      if (stroke.length < 2) {
        if (stroke.length == 1) {
          canvas.drawCircle(stroke[0], 1.2, paint);
        }
        continue;
      }
      final Path path = Path()..moveTo(stroke[0].dx, stroke[0].dy);
      for (int i = 1; i < stroke.length; i++) {
        path.lineTo(stroke[i].dx, stroke[i].dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) => true;
}
