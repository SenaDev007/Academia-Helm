import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'mypresence_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Ma Présence & Congés — réplique de `TeacherPresenceWorkspace.tsx` (web).
//   3 onglets : Ma Présence (historique + KPIs Présent/Retard/Absent/Autre),
//   Heures supplémentaires (liste + déclaration POST),
//   Congés (solde Acquis/Pris/En attente/Solde + demandes + création + annulation).
// ═══════════════════════════════════════════════════════════════════════════

const List<({String id, String label})> kMyPresenceTabs =
    <({String id, String label})>[
  (id: 'presence', label: 'Ma Présence'),
  (id: 'overtime', label: 'Heures sup.'),
  (id: 'leaves', label: 'Congés'),
];

/// Libellés statuts présence — mapping exact du web.
const Map<String, String> kPresenceStatusLabels = <String, String>{
  'PRESENT': 'Présent',
  'LATE': 'Retard',
  'ABSENT': 'Absent',
  'HALF_DAY': 'Demi-journée',
  'MISSION': 'Mission',
};

/// Types de demandes — mapping exact du web.
const Map<String, String> kLeaveTypeLabels = <String, String>{
  'ANNUAL': 'Congé annuel',
  'SICK': 'Maladie',
  'MATERNITY': 'Maternité',
  'PATERNITY': 'Paternité',
  'UNPAID': 'Sans solde',
  'EXCEPTIONAL': 'Exceptionnel',
  'ABSENCE': 'Absence justifiée',
};

/// Libellés statuts demandes — mapping exact du web.
const Map<String, String> kLeaveStatusLabels = <String, String>{
  'PENDING': 'En attente',
  'APPROVED': 'Approuvé',
  'REJECTED': 'Refusé',
  'CANCELLED': 'Annulé',
};

class MyPresenceModuleScreen extends ConsumerStatefulWidget {
  const MyPresenceModuleScreen({super.key});

  @override
  ConsumerState<MyPresenceModuleScreen> createState() =>
      _MyPresenceModuleScreenState();
}

class _MyPresenceModuleScreenState extends ConsumerState<MyPresenceModuleScreen> {
  MyPresenceRepository? _repo;
  String _tab = 'presence';
  bool _loading = true;
  String? _error;
  MyPresenceData? _data;
  bool _saving = false;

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
    _repo ??= MyPresenceRepository(ref.read(apiClientProvider).dio);
    try {
      final MyPresenceData data = await _repo!.load();
      if (!mounted) return;
      setState(() {
        _data = data;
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

  Future<void> _declareOvertime() async {
    final MyPresenceRepository? repo = _repo;
    if (repo == null || _saving) return;
    final TextEditingController dateCtrl =
        TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final TextEditingController hoursCtrl = TextEditingController();
    final TextEditingController reasonCtrl = TextEditingController();
    final bool? ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            18, 18, 18, MediaQuery.of(ctx).viewInsets.bottom + 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('Déclarer une heure supplémentaire',
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900)),
            const SizedBox(height: 14),
            TextField(
              controller: dateCtrl,
              decoration: const InputDecoration(
                labelText: 'Date (AAAA-MM-JJ)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: hoursCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Nombre d\'heures',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: reasonCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Motif (optionnel)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: GradientButton(
                    label: 'Soumettre',
                    icon: Icons.add_circle_outline,
                    height: 42,
                    onPressed: () => Navigator.of(ctx).pop(true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GradientButton(
                    label: 'Annuler',
                    icon: Icons.close,
                    height: 42,
                    onPressed: () => Navigator.of(ctx).pop(false),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final num? hours = num.tryParse(hoursCtrl.text.replaceAll(',', '.'));
    if (hours == null || hours <= 0) {
      _snack('Nombre d\'heures invalide', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await repo.declareOvertime(
        date: dateCtrl.text.trim(),
        hours: hours,
        reason: reasonCtrl.text.trim(),
      );
      _snack('✅ Heure supplémentaire déclarée — validation par la RH');
      await _load();
    } catch (e) {
      _snack('Déclaration impossible : $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// ⭐ 2026-12-12 — POINTAGE PERSONNEL de l'enseignant (demande promoteur) :
  ///    l'enseignant renseigne SON heure d'arrivée du jour — c'est si et
  ///    seulement si il le fait que le système le marque présent ce jour-là
  ///    (plus aucun marquage automatique). Sélecteur d'heure (défaut :
  ///    maintenant), refus honnête des heures futures, doublon refusé serveur.
  Future<void> _selfCheckIn() async {
    final MyPresenceRepository? repo = _repo;
    if (repo == null || _saving) return;
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
      helpText: 'Heure d\u2019arrivée',
      builder: (BuildContext ctx, Widget? child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    final DateTime now = DateTime.now();
    final DateTime declared =
        DateTime(now.year, now.month, now.day, picked.hour, picked.minute);
    if (declared.isAfter(now)) {
      _snack('Heure d\u2019arrivée dans le futur — renseignez l\u2019heure réelle de votre arrivée.',
          error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await repo.manualCheckIn(
        date: now.toIso8601String().substring(0, 10),
        checkIn: declared.toIso8601String(),
      );
      _snack('✅ Présence enregistrée — arrivée '
          '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}. '
          'Votre présence du jour est désormais marquée.');
      await _load();
    } catch (e) {
      // Message EXACT du backend (déjà pointé à HH:MM, …)
      String msg = e.toString();
      if (msg.startsWith('Exception: ')) msg = msg.substring(11);
      _snack(msg, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _createLeave() async {
    final MyPresenceRepository? repo = _repo;
    if (repo == null || _saving) return;
    final TextEditingController startCtrl =
        TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final TextEditingController endCtrl =
        TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final TextEditingController reasonCtrl = TextEditingController();
    String type = 'ANNUAL';
    final bool? ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext bctx, void Function(void Function()) setSheet) =>
            Padding(
          padding: EdgeInsets.fromLTRB(
              18, 18, 18, MediaQuery.of(bctx).viewInsets.bottom + 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Nouvelle demande de congé / absence',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900)),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: type,
                isDense: true,
                decoration: const InputDecoration(
                  labelText: 'Type',
                  border: OutlineInputBorder(),
                ),
                items: <DropdownMenuItem<String>>[
                  for (final MapEntry<String, String> e
                      in kLeaveTypeLabels.entries)
                    DropdownMenuItem<String>(
                        value: e.key, child: Text(e.value, style: const TextStyle(fontSize: 12.5))),
                ],
                onChanged: (String? v) =>
                    setSheet(() => type = v ?? 'ANNUAL'),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: startCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Début (AAAA-MM-JJ)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: endCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Fin (AAAA-MM-JJ)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: reasonCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Motif (optionnel)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Expanded(
                    child: GradientButton(
                      label: 'Soumettre',
                      icon: Icons.send_outlined,
                      height: 42,
                      onPressed: () => Navigator.of(bctx).pop(true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GradientButton(
                      label: 'Annuler',
                      icon: Icons.close,
                      height: 42,
                      onPressed: () => Navigator.of(bctx).pop(false),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    if (startCtrl.text.trim().compareTo(endCtrl.text.trim()) > 0) {
      _snack('La date de fin doit suivre la date de début', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await repo.createLeaveRequest(
        type: type,
        startDate: startCtrl.text.trim(),
        endDate: endCtrl.text.trim(),
        reason: reasonCtrl.text.trim(),
      );
      _snack('✅ Demande soumise — la direction l\'examinera dans le '
          'module RH → Congés & Absences.');
      await _load();
    } catch (e) {
      _snack('Demande impossible : $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _cancelLeave(MyLeaveRequest req) async {
    final MyPresenceRepository? repo = _repo;
    if (repo == null) return;
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Annuler cette demande de congé ?',
            style: TextStyle(fontSize: 16)),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Non'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Oui, annuler',
                style: TextStyle(color: HelmPalette.crimson600)),
          ),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await repo.cancelLeaveRequest(req.id);
      _snack('Demande annulée');
      await _load();
    } catch (e) {
      _snack('Annulation impossible : $e', error: true);
    }
  }

  void _snack(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message, style: const TextStyle(fontSize: 12.5)),
      backgroundColor: error ? HelmPalette.crimson600 : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final MyPresenceData? data = _data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Ma Présence & Congés',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                data?.staffName != null
                    ? 'Personnel : ${data!.staffName}'
                    : 'Pointage, heures supplémentaires et congés',
                style: const TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Onglets ──
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: kMyPresenceTabs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (BuildContext context, int i) {
              final ({String id, String label}) t = kMyPresenceTabs[i];
              final bool active = t.id == _tab;
              return Material(
                color: active ? HelmPalette.navySite : Colors.white,
                borderRadius: BorderRadius.circular(19),
                child: InkWell(
                  onTap: () => setState(() => _tab = t.id),
                  borderRadius: BorderRadius.circular(19),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(
                        color: active
                            ? HelmPalette.navySite
                            : HelmPalette.navySite.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      t.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight:
                            active ? FontWeight.w800 : FontWeight.w600,
                        color:
                            active ? Colors.white : HelmPalette.graphite700,
                      ),
                    ),
                  ),
                ),
              );
            },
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
                  ? ErrorPanel(
                      message: _error!,
                      onRetry: _load,
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: _TabBody(state: this),
                    ),
        ),
      ],
    );
  }
}

class _TabBody extends StatelessWidget {
  const _TabBody({required this.state});

  final _MyPresenceModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    switch (state._tab) {
      case 'overtime':
        return _OvertimeTab(state: state);
      case 'leaves':
        return _LeavesTab(state: state);
      default:
        return _PresenceTab(state: state);
    }
  }
}

// ─── Onglet Ma Présence ─────────────────────────────────────────────────────

class _PresenceTab extends StatelessWidget {
  const _PresenceTab({required this.state});

  final _MyPresenceModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    final List<MyAttendance> list = state._data?.attendances ?? const <MyAttendance>[];
    final int present = list.where((MyAttendance a) => a.status == 'PRESENT').length;
    final int late = list.where((MyAttendance a) => a.status == 'LATE').length;
    final int absent = list.where((MyAttendance a) => a.status == 'ABSENT').length;
    final int other = list
        .where((MyAttendance a) =>
            a.status == 'HALF_DAY' || a.status == 'MISSION')
        .length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        // ⭐ 2026-12-12 — CARTE DE POINTAGE : votre présence n'est JAMAIS
        //    marquée automatiquement — elle est enregistrée uniquement quand
        //    VOUS renseignez votre heure d'arrivée du jour (bouton ci-dessous).
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: <Color>[Color(0xFF0F766E), Color(0xFF115E59)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Row(
                children: <Widget>[
                  Icon(Icons.touch_app_outlined, size: 18, color: Colors.white),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Pointer mon arrivée du jour',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Votre présence n\u2019est marquée que par VOTRE pointage : '
                'renseignez votre heure d\u2019arrivée à chaque jour. Sans '
                'pointage, la journée figure « non pointée ».',
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.4,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: GradientButton(
                  label: state._saving ? 'Enregistrement…' : 'Renseigner mon heure d\u2019arrivée',
                  icon: Icons.access_time_filled_outlined,
                  loading: state._saving,
                  height: 44,
                  onPressed: state._selfCheckIn,
                ),
              ),
            ],
          ),
        ),
        Row(
          children: <Widget>[
            _KpiChip(label: 'Présent', value: present, color: const Color(0xFF059669)),
            const SizedBox(width: 6),
            _KpiChip(label: 'Retard', value: late, color: const Color(0xFFD97706)),
            const SizedBox(width: 6),
            _KpiChip(label: 'Absent', value: absent, color: const Color(0xFFDC2626)),
            const SizedBox(width: 6),
            _KpiChip(label: 'Autre', value: other, color: HelmPalette.navy600),
          ],
        ),
        const SizedBox(height: 14),
        const Text(
          'HISTORIQUE (60 DERNIERS POINTAGES)',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
            color: HelmPalette.graphite500,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        if (list.isEmpty)
          const _EmptyCard(
              message:
                  'Aucun pointage enregistré. La direction marque votre '
                  'présence depuis le module RH.')
        else
          ...list.map(_AttendanceTile.new),
      ],
    );
  }
}

class _KpiChip extends StatelessWidget {
  const _KpiChip({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: Column(
          children: <Widget>[
            Text('$value',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: color)),
            Text(label,
                style: const TextStyle(
                    fontSize: 9.5, color: HelmPalette.graphite500)),
          ],
        ),
      ),
    );
  }
}

class _AttendanceTile extends StatelessWidget {
  const _AttendanceTile(this.a);

  final MyAttendance a;

  @override
  Widget build(BuildContext context) {
    final Color color = switch (a.status) {
      'PRESENT' => const Color(0xFFECFDF5),
      'LATE' => const Color(0xFFFFFBEB),
      'ABSENT' => const Color(0xFFFFF1F2),
      'HALF_DAY' => const Color(0xFFEFF6FF),
      _ => const Color(0xFFF5F3FF),
    };
    final Color fg = switch (a.status) {
      'PRESENT' => const Color(0xFF059669),
      'LATE' => const Color(0xFFD97706),
      'ABSENT' => const Color(0xFFDC2626),
      'HALF_DAY' => HelmPalette.navy600,
      _ => const Color(0xFF7C3AED),
    };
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
                  _frDate(a.date),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  'Entrée : ${_time(a.checkIn)} — Sortie : ${_time(a.checkOut)}'
                  '${a.hoursWorked != null ? ' • ${a.hoursWorked} h' : ''}',
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              kPresenceStatusLabels[a.status] ?? a.status,
              style: TextStyle(
                  fontSize: 9, fontWeight: FontWeight.w900, color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Onglet Heures supplémentaires ──────────────────────────────────────────

class _OvertimeTab extends StatelessWidget {
  const _OvertimeTab({required this.state});

  final _MyPresenceModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    final List<MyOvertime> list = state._data?.overtime ?? const <MyOvertime>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        GradientButton(
          label: 'Déclarer une heure supplémentaire',
          icon: Icons.add_circle_outline,
          height: 44,
          onPressed: state._saving ? null : () => state._declareOvertime(),
        ),
        const SizedBox(height: 14),
        const Text(
          'MES DÉCLARATIONS',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
            color: HelmPalette.graphite500,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        if (list.isEmpty)
          const _EmptyCard(message: 'Aucune heure supplémentaire déclarée.')
        else
          ...list.map(_OvertimeTile.new),
      ],
    );
  }
}

class _OvertimeTile extends StatelessWidget {
  const _OvertimeTile(this.o);

  final MyOvertime o;

  @override
  Widget build(BuildContext context) {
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
                  '${_frDate(o.date)} — ${o.hours} h',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (o.notes != null)
                  Text(
                    o.notes!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10.5, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: o.validated
                  ? const Color(0xFFDCFCE7)
                  : const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              o.validated ? 'Validée' : 'En attente',
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w900,
                color: o.validated
                    ? const Color(0xFF166534)
                    : const Color(0xFF92400E),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Onglet Congés ──────────────────────────────────────────────────────────

class _LeavesTab extends StatelessWidget {
  const _LeavesTab({required this.state});

  final _MyPresenceModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    final MyPresenceData? data = state._data;
    final MyLeaveBalance? balance = data?.balance;
    final List<MyLeaveRequest> list = data?.requests ?? const <MyLeaveRequest>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        // Solde (miroir des 4 cellules du web)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: balance == null
              ? const Text(
                  'Solde de congés indisponible pour le moment.',
                  style: TextStyle(
                      fontSize: 11, color: HelmPalette.graphite500),
                )
              : Row(
                  children: <Widget>[
                    _BalanceCell(label: 'Acquis', value: balance.earned, color: HelmPalette.graphite900),
                    _BalanceCell(label: 'Pris', value: balance.taken, color: const Color(0xFFDC2626)),
                    _BalanceCell(label: 'En attente', value: balance.pending, color: const Color(0xFFD97706)),
                    _BalanceCell(label: 'Disponible', value: balance.balance, color: const Color(0xFF1A2BA6)),
                  ],
                ),
        ),
        const SizedBox(height: 12),
        GradientButton(
          label: 'Nouvelle demande de congé / absence',
          icon: Icons.post_add_outlined,
          height: 44,
          onPressed: state._saving ? null : () => state._createLeave(),
        ),
        const SizedBox(height: 14),
        const Text(
          'MES DEMANDES',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
            color: HelmPalette.graphite500,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        if (list.isEmpty)
          const _EmptyCard(message: 'Aucune demande de congé ou d\'absence.')
        else
          ...list.map((MyLeaveRequest r) => _LeaveTile(r, state._cancelLeave)),
      ],
    );
  }
}

class _BalanceCell extends StatelessWidget {
  const _BalanceCell({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final num value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: <Widget>[
          Text('$value j',
              style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w900, color: color)),
          Text(label,
              style: const TextStyle(
                  fontSize: 9, color: HelmPalette.graphite500)),
        ],
      ),
    );
  }
}

class _LeaveTile extends StatelessWidget {
  const _LeaveTile(this.req, this.onCancel);

  final MyLeaveRequest req;
  final Future<void> Function(MyLeaveRequest) onCancel;

  @override
  Widget build(BuildContext context) {
    final Color statusColor = switch (req.status) {
      'PENDING' => const Color(0xFFD97706),
      'APPROVED' => const Color(0xFF059669),
      'REJECTED' => const Color(0xFFDC2626),
      _ => const Color(0xFF64748B),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  kLeaveTypeLabels[req.type] ?? req.type,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              Text(
                kLeaveStatusLabels[req.status] ?? req.status,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: statusColor,
                ),
              ),
            ],
          ),
          Text(
            '${_frDate(req.startDate)} → ${_frDate(req.endDate)}',
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          if (req.reason != null && req.reason!.isNotEmpty)
            Text(
              req.reason!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 10.5, color: HelmPalette.graphite700),
            ),
          if (req.status == 'REJECTED' && req.rejectedReason != null)
            Text(
              'Motif du refus : ${req.rejectedReason}',
              style: const TextStyle(
                  fontSize: 10, color: Color(0xFFDC2626)),
            ),
          if (req.status == 'PENDING') ...<Widget>[
            const SizedBox(height: 6),
            SizedBox(
              height: 28,
              child: TextButton.icon(
                onPressed: () => onCancel(req),
                icon: const Icon(Icons.close, size: 14),
                label: const Text('Annuler la demande',
                    style: TextStyle(fontSize: 11)),
                style: TextButton.styleFrom(
                  foregroundColor: HelmPalette.crimson600,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Utilitaires ────────────────────────────────────────────────────────────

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

String _time(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final RegExpMatch? m = RegExp(r'(\d{2}:\d{2})').firstMatch(iso);
  return m?.group(1) ?? iso;
}

String _frDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}
