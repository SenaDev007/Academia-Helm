// ═══════════════════════════════════════════════════════════════════════════
// Modals de l'onglet « Recouvrement & Arriérés » (module Finance, mobile).
// Répliques 1:1 des modals web de `RecoveryContent.tsx` :
//   • ArrearPaymentModal   → POST /finance/collection/arrears/:id/payment
//   • EditArrearModal      → PATCH /finance/collection/arrears/:id
//   • Write-off            → POST /finance/collection/arrears/:id/write-off
//   • ManualReminderModal  → POST /finance/recovery-reminders/:arrearId/notify
//         { channels:['email','helm_connect'], level } — fallback ancien
//         système POST /finance/recovery-reminders/manual { studentAccountId }
//   • ManualArrearModal    → POST /finance/collection/arrears/manual
//   • ImportArrearsModal   → GET template + POST preview/run { fileDataUrl }
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'finance_tab_recovery.dart';
import 'package:intl/intl.dart';

final NumberFormat _kNum = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_kNum.format(v ?? 0)} F CFA';

const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kAmber600 = Color(0xFFD97706);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate900 = Color(0xFF0F172A);
const Color _kBlue600 = HelmPalette.navy600;
const Color _kEmerald600 = Color(0xFF059669);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kAmber100 = Color(0xFFFEF3C7);
const Color _kAmber200 = Color(0xFFFDE68A);
const Color _kAmber300 = Color(0xFFFCD34D);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber800 = Color(0xFF92400E);
const Color _kIndigo600 = Color(0xFF4F46E5);
const Color _kOrange600 = Color(0xFFEA580C);
const Color _kViolet600 = Color(0xFF7C3AED);

// ── Niveaux de relance (même config que MANUAL_LEVEL_OPTIONS web) ──
const List<({String value, String label, String desc})> _kManualLevels =
    <({String value, String label, String desc})>[
  (value: 'PREMIERE_RELANCE', label: 'Première relance (J+3)', desc: 'Rappel de paiement'),
  (value: 'DEUXIEME_RELANCE', label: 'Deuxième relance (J+7)', desc: 'Rappel urgent'),
  (value: 'MISE_EN_DEMEURE', label: 'Mise en demeure (J+15)', desc: 'Mise en demeure finale'),
];

// ── Méthodes de paiement (ArrearPaymentModal web) ──
const List<({String value, String label})> _kPaymentMethods =
    <({String value, String label})>[
  (value: 'CASH', label: 'Espèces'),
  (value: 'MOBILE_MONEY', label: 'Mobile Money'),
  (value: 'WIRE', label: 'Virement bancaire'),
];

String _labelOf(List<({String value, String label})> list, String value) {
  for (final ({String value, String label}) it in list) {
    if (it.value == value) return it.label;
  }
  return value;
}

// ═══════════════════════════════════════════════════════════════════════════
// 1. Encaissement d'un arriéré — POST /finance/collection/arrears/:id/payment
// ═══════════════════════════════════════════════════════════════════════════
class ArrearPaymentSheet extends StatefulWidget {
  const ArrearPaymentSheet({
    required this.arrear,
    required this.onSubmit,
    super.key,
  });

  final RecoveryArrear arrear;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<ArrearPaymentSheet> createState() => _ArrearPaymentSheetState();
}

class _ArrearPaymentSheetState extends State<ArrearPaymentSheet> {
  late final TextEditingController _amountCtrl = TextEditingController(
      text: widget.arrear.balanceDue == 0
          ? ''
          : _trimNum(widget.arrear.balanceDue));
  String _paymentMethod = 'CASH';
  final TextEditingController _referenceCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _amountCtrl.dispose();
    _referenceCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  double get _parsedAmount =>
      double.tryParse(_amountCtrl.text.replaceAll(',', '.')) ?? 0;
  bool get _amountInvalid =>
      _parsedAmount <= 0 ||
      _parsedAmount > widget.arrear.balanceDue + 1e-9;
  double get _newRemaining {
    final double v = _amountInvalid ? 0 : _parsedAmount;
    final double r = widget.arrear.balanceDue - v;
    return r < 0 ? 0 : r;
  }

  @override
  Widget build(BuildContext context) {
    final bool valid = !_amountInvalid && !_submitting;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _kEmerald600.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.payments_outlined,
                      size: 18, color: _kEmerald700),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Encaisser / marquer payé',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800,
                        color: _kSlate900),
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.close, size: 20, color: _kSlate400),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Crée une FinanceTransaction PAYMENT ; le compte élève et '
              "l'arriéré sont recalculés automatiquement.",
              style: TextStyle(fontSize: 11, color: _kSlate500, height: 1.4),
            ),
            const SizedBox(height: 12),
            // Élève + frais + solde actuel
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _kSlate100,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    widget.arrear.studentName.isEmpty
                        ? '—'
                        : widget.arrear.studentName,
                    style: const TextStyle(fontSize: 13,
                        fontWeight: FontWeight.w800, color: _kSlate900),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${widget.arrear.feeLabel} · Solde : ${_money(widget.arrear.balanceDue)}',
                    style: const TextStyle(fontSize: 11.5, color: _kSlate600),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _Field(label: 'Montant encaissé (XOF) *',
                controller: _amountCtrl,
                hint: '0',
                keyboardType: TextInputType.number,
                error: _amountInvalid && _amountCtrl.text.isNotEmpty
                    ? 'Le montant doit être > 0 et ≤ ${_money(widget.arrear.balanceDue)}'
                    : null,
                onChanged: (_) => setState(() {})),
            const SizedBox(height: 10),
            Text(
              'MÉTHODE DE PAIEMENT'.toUpperCase(),
              style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800,
                  color: _kSlate600, letterSpacing: 0.5),
            ),
            const SizedBox(height: 5),
            Row(
              children: <Widget>[
                for (int i = 0; i < _kPaymentMethods.length; i++)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(left: i == 0 ? 0 : 6),
                      child: GestureDetector(
                        onTap: () => setState(() =>
                            _paymentMethod = _kPaymentMethods[i].value),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _paymentMethod == _kPaymentMethods[i].value
                                ? HelmPalette.navySite
                                : Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color: _paymentMethod == _kPaymentMethods[i].value
                                    ? HelmPalette.navySite
                                    : HelmPalette.borderInput),
                          ),
                          child: Text(
                            _kPaymentMethods[i].label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: _paymentMethod == _kPaymentMethods[i].value
                                    ? Colors.white
                                    : _kSlate600),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            _Field(label: 'Référence (optionnel)',
                controller: _referenceCtrl, hint: 'N° reçu, transaction...'),
            const SizedBox(height: 10),
            _Field(label: 'Notes (optionnel)',
                controller: _notesCtrl, hint: 'Observation...', maxLines: 2),
            if (!_amountInvalid) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _kAmber50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _kAmber200),
                ),
                child: Text(
                  'Nouveau solde restant : ${_money(_newRemaining)}',
                  style: const TextStyle(fontSize: 12,
                      fontWeight: FontWeight.w800, color: _kAmber800),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Material(
              color: valid ? _kEmerald600 : _kSlate400,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: valid ? _submit : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  child: Center(
                    child: Text(
                      _submitting ? 'Enregistrement...' : 'Encaisser',
                      style: const TextStyle(color: Colors.white,
                          fontWeight: FontWeight.w800, fontSize: 13.5),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_amountInvalid || _submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(<String, dynamic>{
        'amount': _parsedAmount,
        'paymentMethod': _paymentMethod,
        if (_referenceCtrl.text.trim().isNotEmpty)
          'reference': _referenceCtrl.text.trim(),
        if (_notesCtrl.text.trim().isNotEmpty) 'notes': _notesCtrl.text.trim(),
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 2. Modification d'un arriéré — PATCH /finance/collection/arrears/:id
// ═══════════════════════════════════════════════════════════════════════════
class EditArrearSheet extends StatefulWidget {
  const EditArrearSheet({
    required this.arrear,
    required this.onSubmit,
    super.key,
  });

  final RecoveryArrear arrear;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<EditArrearSheet> createState() => _EditArrearSheetState();
}

class _EditArrearSheetState extends State<EditArrearSheet> {
  late final TextEditingController _dueCtrl = TextEditingController(
      text: _trimNum(widget.arrear.totalDue));
  late final TextEditingController _paidCtrl = TextEditingController(
      text: _trimNum(widget.arrear.totalPaid));
  late final TextEditingController _notesCtrl =
      TextEditingController(text: widget.arrear.notes);
  bool _submitting = false;

  @override
  void dispose() {
    _dueCtrl.dispose();
    _paidCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  double get _parsedDue =>
      double.tryParse(_dueCtrl.text.replaceAll(',', '.')) ?? 0;
  double get _parsedPaid =>
      double.tryParse(_paidCtrl.text.replaceAll(',', '.')) ?? 0;
  bool get _invalid =>
      _parsedPaid < 0 || _parsedDue < 0 || _parsedPaid > _parsedDue;
  bool get _dirty =>
      _parsedDue != widget.arrear.totalDue ||
      _parsedPaid != widget.arrear.totalPaid ||
      _notesCtrl.text != widget.arrear.notes;

  @override
  Widget build(BuildContext context) {
    final bool valid = !_invalid && _dirty && !_submitting;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _kIndigo600.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.edit_outlined,
                      size: 18, color: _kIndigo600),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    "Modifier l'arriéré",
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800,
                        color: _kSlate900),
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.close, size: 20, color: _kSlate400),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              "Corrige une erreur de saisie. Le backend recalcule le solde, le "
              "statut et le niveau de gravité, et resynchronise le compte élève.",
              style: TextStyle(fontSize: 11, color: _kSlate500, height: 1.4),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _kSlate100,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    widget.arrear.studentName.isEmpty ? '—' : widget.arrear.studentName,
                    style: const TextStyle(fontSize: 13,
                        fontWeight: FontWeight.w800, color: _kSlate900),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${widget.arrear.feeLabel} · Dû ${_money(widget.arrear.totalDue)} '
                    '· Payé ${_money(widget.arrear.totalPaid)} · '
                    'Solde ${_money(widget.arrear.balanceDue)}',
                    style: const TextStyle(fontSize: 11.5, color: _kSlate600),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: _Field(
                      label: 'Total dû (XOF) *',
                      controller: _dueCtrl,
                      hint: '0',
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {})),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Field(
                      label: 'Total payé (XOF) *',
                      controller: _paidCtrl,
                      hint: '0',
                      keyboardType: TextInputType.number,
                      error: _parsedPaid > _parsedDue && !_invalid
                          ? null
                          : (_invalid && _parsedPaid > _parsedDue
                              ? 'Payé > Dû'
                              : null),
                      onChanged: (_) => setState(() {})),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _Field(label: 'Notes', controller: _notesCtrl, hint: 'Observation...',
                maxLines: 2, onChanged: (_) => setState(() {})),
            if (_dirty && !_invalid) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _kAmber50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _kAmber200),
                ),
                child: Text(
                  'Nouveau solde : ${_money(_parsedDue - _parsedPaid)}',
                  style: const TextStyle(fontSize: 12,
                      fontWeight: FontWeight.w800, color: _kAmber800),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Material(
              color: valid ? _kIndigo600 : _kSlate400,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: valid ? _submit : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  child: Center(
                    child: Text(
                      _submitting ? 'Enregistrement...' : 'Enregistrer',
                      style: const TextStyle(color: Colors.white,
                          fontWeight: FontWeight.w800, fontSize: 13.5),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_invalid || !_dirty || _submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(<String, dynamic>{
        'totalDue': _parsedDue,
        'totalPaid': _parsedPaid,
        if (_notesCtrl.text.trim().isNotEmpty) 'notes': _notesCtrl.text.trim(),
        'reason': 'Correction manuelle depuis le tableau des arriérés',
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 3. Abandon de créance (write-off) — POST .../arrears/:id/write-off
// ═══════════════════════════════════════════════════════════════════════════
class WriteOffSheet extends StatefulWidget {
  const WriteOffSheet({
    required this.arrear,
    required this.onSubmit,
    super.key,
  });

  final RecoveryArrear arrear;
  final Future<void> Function(String reason) onSubmit;

  @override
  State<WriteOffSheet> createState() => _WriteOffSheetState();
}

class _WriteOffSheetState extends State<WriteOffSheet> {
  final TextEditingController _reasonCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool valid = _reasonCtrl.text.trim().isNotEmpty && !_submitting;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _kRose600.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.block_outlined,
                      size: 18, color: _kRose600),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Abandonner la créance',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800,
                        color: _kSlate900),
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.close, size: 20, color: _kSlate400),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _kSlate100,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${widget.arrear.studentName} · Solde restant '
                '${_money(widget.arrear.balanceDue)}',
                style: const TextStyle(fontSize: 12.5,
                    fontWeight: FontWeight.w700, color: _kSlate800),
              ),
            ),
            const SizedBox(height: 12),
            _Field(
                label: 'Motif de l\u2019abandon *',
                controller: _reasonCtrl,
                hint: 'Ex. départ définitif, décision du promoteur...',
                maxLines: 3,
                onChanged: (_) => setState(() {})),
            const SizedBox(height: 14),
            Material(
              color: valid ? _kRose600 : _kSlate400,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: valid ? () => widget.onSubmit(_reasonCtrl.text.trim()) : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  child: Center(
                    child: Text(
                      _submitting ? 'Enregistrement...' : 'Abandonner la créance',
                      style: const TextStyle(color: Colors.white,
                          fontWeight: FontWeight.w800, fontSize: 13.5),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 4. Relance manuelle multi-canal — ManualReminderModal web.
// Sélection d'un compte élève (avec arriéré actif de préférence) + niveau.
// ═══════════════════════════════════════════════════════════════════════════
class ManualReminderSheet extends ConsumerStatefulWidget {
  const ManualReminderSheet({
    required this.repo,
    required this.yearId,
    required this.arrears,
    required this.onDone,
    super.key,
  });

  final RecoveryRepo repo;
  final String yearId;
  final List<RecoveryArrear> arrears;
  final VoidCallback onDone;

  @override
  ConsumerState<ManualReminderSheet> createState() =>
      _ManualReminderSheetState();
}

class _ManualReminderSheetState extends ConsumerState<ManualReminderSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _levelId = '';
  String _classId = '';
  String? _accountId;
  String _level = 'PREMIERE_RELANCE';

  bool _loading = true;
  List<RecoveryAccount> _accounts = const <RecoveryAccount>[];
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final List<RecoveryAccount> accs = await widget.repo.studentAccounts(widget.yearId);
    if (!mounted) return;
    setState(() {
      _accounts = accs;
      _loading = false;
    });
  }

  // Comptes filtrés (classe + recherche) — pattern ManualReminderModal.
  List<RecoveryAccount> get _filtered {
    Iterable<RecoveryAccount> out = _accounts;
    if (_classId.isNotEmpty) {
      out = out.where((RecoveryAccount a) => a.classId == _classId);
    }
    final String q = _searchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      out = out.where((RecoveryAccount a) =>
          a.name.toLowerCase().contains(q) ||
          a.matricule.toLowerCase().contains(q));
    }
    return out.toList();
  }

  List<RecoveryClass> get _classes {
    final Set<String> seen = <String>{};
    final List<RecoveryClass> out = <RecoveryClass>[];
    for (final RecoveryAccount a in _accounts) {
      if (a.classId.isNotEmpty && !seen.contains(a.classId)) {
        seen.add(a.classId);
        out.add(RecoveryClass(id: a.classId, name: a.className));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        minChildSize: 0.55,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: HelmPalette.navySite,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.send_outlined, color: Colors.white, size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Relance manuelle multi-canal',
                          style: TextStyle(color: Colors.white,
                              fontSize: 14.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: const Icon(Icons.close, size: 20, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: sc,
                    padding: const EdgeInsets.all(16),
                    children: <Widget>[
                      const Text(
                        'Sélectionnez un élève, choisissez le niveau de relance, '
                        'puis envoyez par email et Helm Connect au parent '
                        '(contact du responsable légal).',
                        style: TextStyle(fontSize: 11.5, color: _kSlate600,
                            height: 1.5),
                      ),
                      const SizedBox(height: 14),
                      if (_loading)
                        const ShimmerBox(width: double.infinity, height: 44, radius: 10)
                      else ...<Widget>[
                        // Niveau de relance
                        Text(
                          'NIVEAU DE RELANCE'.toUpperCase(),
                          style: const TextStyle(fontSize: 9.5,
                              fontWeight: FontWeight.w800, color: _kSlate600,
                              letterSpacing: 0.5),
                        ),
                        const SizedBox(height: 6),
                        for (final ({String value, String label, String desc}) lvl
                            in _kManualLevels)
                          _levelRow(lvl),
                        const SizedBox(height: 12),
                        // Recherche
                        TextField(
                          controller: _searchCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: 'Rechercher un élève...',
                            prefixIcon: const Icon(Icons.search, size: 18,
                                color: _kSlate400),
                            isDense: true,
                            filled: true,
                            fillColor: HelmPalette.cloud,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: HelmPalette.borderInput),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: _kBlue600),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // Liste des comptes (élèves) — 8 premiers
                        for (final RecoveryAccount a in _filtered.take(8))
                          _accountRow(a),
                        if (_filtered.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 14),
                            child: Text(
                              'Aucun compte élève trouvé.',
                              style: TextStyle(fontSize: 12, color: _kSlate500),
                            ),
                          ),
                        const SizedBox(height: 12),
                        Material(
                          color: (_accountId != null && !_sending)
                              ? _kOrange600
                              : _kSlate400,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: _accountId != null && !_sending ? _send : null,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              child: Center(
                                child: Text(
                                  _sending
                                      ? 'Envoi en cours...'
                                      : 'Envoyer la relance (Email + Helm Connect)',
                                  style: const TextStyle(color: Colors.white,
                                      fontWeight: FontWeight.w800, fontSize: 13),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _levelRow(({String value, String label, String desc}) lvl) {
    final bool active = _level == lvl.value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        onTap: () => setState(() => _level = lvl.value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: active ? _kAmber50 : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: active ? _kAmber300 : HelmPalette.borderInput,
                width: active ? 1.6 : 1),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                active ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 15,
                color: active ? _kAmber700 : _kSlate400,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      lvl.label,
                      style: TextStyle(fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: active ? _kAmber800 : _kSlate800),
                    ),
                    Text(
                      lvl.desc,
                      style: const TextStyle(fontSize: 10, color: _kSlate500),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _accountRow(RecoveryAccount a) {
    final bool selected = a.accountId == _accountId;
    // Arriéré actif correspondant (studentId) — comme le web.
    final RecoveryArrear? arrear = widget.arrears
        .where((RecoveryArrear r) => r.studentId == a.studentId)
        .toList()
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        onTap: () => setState(() => _accountId = a.accountId),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? _kBlue600.withValues(alpha: 0.08) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: selected ? _kBlue600 : HelmPalette.borderInput,
                width: selected ? 1.6 : 1),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 15,
                color: selected ? _kBlue600 : _kSlate400,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      a.name.isEmpty ? '—' : a.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12,
                          fontWeight: FontWeight.w700, color: _kSlate900),
                    ),
                    Text(
                      '${a.className.isEmpty ? 'sans classe' : a.className}'
                      '${arrear != null ? ' · arriéré ${_money(arrear.balanceDue)}' : ''}',
                      style: const TextStyle(fontSize: 10, color: _kSlate500),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _send() async {
    final String? accId = _accountId;
    if (accId == null || _sending) return;
    setState(() => _sending = true);
    final String result = await widget.repo.sendManualReminder(
      accountId: accId,
      level: _level,
      arrears: widget.arrears,
    );
    if (!mounted) return;
    setState(() => _sending = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(result),
      backgroundColor: result.startsWith('✅') ? HelmPalette.navySite : const Color(0xFFDC2626),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ));
    if (result.startsWith('✅') || result.startsWith('⚠️')) {
      widget.onDone();
      Navigator.of(context).pop();
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 5. Saisie manuelle d'un arriéré — ManualArrearModal web.
// ═══════════════════════════════════════════════════════════════════════════
class ManualArrearSheet extends ConsumerStatefulWidget {
  const ManualArrearSheet({
    required this.repo,
    required this.yearId,
    required this.yearName,
    required this.onDone,
    super.key,
  });

  final RecoveryRepo repo;
  final String yearId;
  final String yearName;
  final VoidCallback onDone;

  @override
  ConsumerState<ManualArrearSheet> createState() => _ManualArrearSheetState();
}

class _ManualArrearSheetState extends ConsumerState<ManualArrearSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _classId = '';
  String? _studentId;
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _yearNameCtrl =
      TextEditingController(text: '');
  final TextEditingController _reasonCtrl = TextEditingController();
  bool _loading = true;
  List<RecoveryAccount> _accounts = const <RecoveryAccount>[];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _amountCtrl.dispose();
    _yearNameCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final List<RecoveryAccount> accs = await widget.repo.studentAccounts(widget.yearId);
    if (!mounted) return;
    setState(() {
      _accounts = accs;
      _loading = false;
    });
  }

  List<RecoveryAccount> get _filtered {
    Iterable<RecoveryAccount> out = _accounts;
    if (_classId.isNotEmpty) {
      out = out.where((RecoveryAccount a) => a.classId == _classId);
    }
    final String q = _searchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      out = out.where((RecoveryAccount a) =>
          a.name.toLowerCase().contains(q) ||
          a.matricule.toLowerCase().contains(q));
    }
    return out.toList();
  }

  List<RecoveryClass> get _classes {
    final Set<String> seen = <String>{};
    final List<RecoveryClass> out = <RecoveryClass>[];
    for (final RecoveryAccount a in _accounts) {
      if (a.classId.isNotEmpty && !seen.contains(a.classId)) {
        seen.add(a.classId);
        out.add(RecoveryClass(id: a.classId, name: a.className));
      }
    }
    return out;
  }

  double get _amount =>
      double.tryParse(_amountCtrl.text.replaceAll(',', '.')) ?? 0;

  @override
  Widget build(BuildContext context) {
    final bool valid = _studentId != null &&
        _amount > 0 &&
        !_saving;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        minChildSize: 0.55,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _kAmber600,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.add_alert_outlined,
                          color: Colors.white, size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Saisir un arriéré',
                          style: TextStyle(color: Colors.white,
                              fontSize: 14.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: const Icon(Icons.close, size: 20, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: sc,
                    padding: const EdgeInsets.all(16),
                    children: <Widget>[
                      const Text(
                        'Onboarding nouveaux clients : enregistrez les arriérés '
                        'existants (sur papier) dans le système. Si l\u2019année '
                        'scolaire saisie n\u2019existe pas, elle est créée '
                        'automatiquement.',
                        style: TextStyle(fontSize: 11.5, color: _kSlate600,
                            height: 1.5),
                      ),
                      const SizedBox(height: 14),
                      if (_loading)
                        const ShimmerBox(width: double.infinity, height: 44, radius: 10)
                      else ...<Widget>[
                        TextField(
                          controller: _searchCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: 'Rechercher un élève...',
                            prefixIcon: const Icon(Icons.search, size: 18,
                                color: _kSlate400),
                            isDense: true,
                            filled: true,
                            fillColor: HelmPalette.cloud,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: HelmPalette.borderInput),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: _kBlue600),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final RecoveryAccount a in _filtered.take(8))
                          _accountRow(a),
                        if (_filtered.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 14),
                            child: Text(
                              'Aucun compte élève trouvé.',
                              style: TextStyle(fontSize: 12, color: _kSlate500),
                            ),
                          ),
                        const SizedBox(height: 10),
                        _Field(
                            label: 'Montant de l\u2019arriéré (XOF) *',
                            controller: _amountCtrl,
                            hint: '0',
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {})),
                        const SizedBox(height: 10),
                        _Field(
                            label: 'Année scolaire '
                                '(vide = ${widget.yearName.isEmpty ? 'année active' : widget.yearName})',
                            controller: _yearNameCtrl,
                            hint: 'ex. 2024-2025'),
                        const SizedBox(height: 10),
                        _Field(
                            label: 'Motif (optionnel)',
                            controller: _reasonCtrl,
                            hint: 'ex. solde 2023-2024 non réglé', maxLines: 2),
                        const SizedBox(height: 14),
                        Material(
                          color: valid ? _kAmber600 : _kSlate400,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: valid ? _save : null,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              child: Center(
                                child: Text(
                                  _saving ? 'Enregistrement...' : 'Enregistrer l\u2019arriéré',
                                  style: const TextStyle(color: Colors.white,
                                      fontWeight: FontWeight.w800, fontSize: 13.5),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _accountRow(RecoveryAccount a) {
    final bool selected = a.studentId == _studentId;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        onTap: () => setState(() => _studentId = a.studentId),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? _kAmber100 : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: selected ? _kAmber600 : HelmPalette.borderInput,
                width: selected ? 1.6 : 1),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 15,
                color: selected ? _kAmber700 : _kSlate400,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      a.name.isEmpty ? '—' : a.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12,
                          fontWeight: FontWeight.w700, color: _kSlate900),
                    ),
                    Text(
                      a.className.isEmpty ? 'sans classe' : a.className,
                      style: const TextStyle(fontSize: 10, color: _kSlate500),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_studentId == null || _amount <= 0 || _saving) return;
    setState(() => _saving = true);
    final String yearName = _yearNameCtrl.text.trim().isNotEmpty
        ? _yearNameCtrl.text.trim()
        : widget.yearName;
    try {
      final String msg = await widget.repo.createManualArrear(
        studentId: _studentId!,
        amount: _amount,
        yearName: yearName,
        reason: _reasonCtrl.text.trim().isNotEmpty
            ? _reasonCtrl.text.trim()
            : null,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: HelmPalette.navySite,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ));
      widget.onDone();
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.message),
          backgroundColor: const Color(0xFFDC2626),
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: const Color(0xFFDC2626),
        ));
      }
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 6. Import d'arriérés — ImportArrearsModal web
//    (GET /finance/arrears-import/template + POST preview/run fileDataUrl).
// ═══════════════════════════════════════════════════════════════════════════
class ImportArrearsSheet extends StatefulWidget {
  const ImportArrearsSheet({
    required this.repo,
    required this.yearId,
    required this.onDone,
    super.key,
  });

  final RecoveryRepo repo;
  final String yearId;
  final VoidCallback onDone;

  @override
  State<ImportArrearsSheet> createState() => _ImportArrearsSheetState();
}

class _ImportArrearsSheetState extends State<ImportArrearsSheet> {
  String _step = 'upload'; // upload | preview | importing | done
  String? _fileName;
  String? _fileDataUrl;
  bool _loading = false;
  int _totalRows = 0, _validRows = 0, _invalidRows = 0;
  List<Map<String, dynamic>> _rows = const <Map<String, dynamic>>[];
  Map<String, dynamic>? _runResult;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.5,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                        colors: <Color>[Color(0xFF8B5CF6), _kViolet600]),
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.upload_outlined,
                          color: Colors.white, size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          "Import d'arriérés",
                          style: TextStyle(color: Colors.white,
                              fontSize: 14.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: const Icon(Icons.close, size: 20, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: sc,
                    padding: const EdgeInsets.all(16),
                    children: _buildSteps(),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _buildSteps() {
    switch (_step) {
      case 'preview':
        return _buildPreview();
      case 'done':
        return _buildDone();
      default:
        return _buildUpload();
    }
  }

  List<Widget> _buildUpload() {
    return <Widget>[
      const Text(
        'Importez en masse les arriérés existants depuis un fichier Excel '
        '(élève, année, montant dû, montant payé, motif).',
        style: TextStyle(fontSize: 12, color: _kSlate600, height: 1.5),
      ),
      const SizedBox(height: 12),
      _actionRow(
        icon: Icons.download_outlined,
        color: _kViolet600,
        label: '1. Télécharger le template Excel',
        onTap: _downloadTemplate,
        busy: _loading,
      ),
      const SizedBox(height: 10),
      _actionRow(
        icon: Icons.upload_file_outlined,
        color: _kBlue600,
        label: _fileName ?? '2. Sélectionner le fichier .xlsx rempli',
        onTap: _pickFile,
        busy: false,
      ),
      const SizedBox(height: 6),
      const Text(
        'Formats acceptés : .xlsx, .xls',
        style: TextStyle(fontSize: 10.5, color: _kSlate400),
      ),
      const SizedBox(height: 14),
      Material(
        color: _fileDataUrl != null && !_loading ? _kViolet600 : _kSlate400,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _fileDataUrl != null && !_loading ? _runPreview : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Center(
              child: Text(_loading ? 'Validation...' : 'Valider le fichier',
                  style: const TextStyle(color: Colors.white,
                      fontWeight: FontWeight.w800, fontSize: 13.5)),
            ),
          ),
        ),
      ),
    ];
  }

  Widget _actionRow({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
    required bool busy,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderInput),
          ),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5,
                      fontWeight: FontWeight.w700, color: _kSlate800),
                ),
              ),
              if (busy)
                const SizedBox(
                  width: 14, height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: _kViolet600),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildPreview() {
    return <Widget>[
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _invalidRows > 0 ? _kAmber50 : _kSlate100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: _invalidRows > 0 ? _kAmber200 : HelmPalette.borderLight),
        ),
        child: Text(
          _invalidRows > 0
              ? 'Validation terminée : $_validRows ligne(s) valide(s), '
                  '$_invalidRows avec erreur(s).'
              : 'Validation réussie : $_validRows ligne(s) valide(s).',
          style: TextStyle(
              fontSize: 12.5, fontWeight: FontWeight.w800,
              color: _invalidRows > 0 ? _kAmber800 : _kEmerald700),
        ),
      ),
      const SizedBox(height: 10),
      for (final Map<String, dynamic> r in _rows) _previewRow(r),
      const SizedBox(height: 12),
      Material(
        color: _loading ? _kSlate400 : _kViolet600,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _loading ? null : _runImport,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Center(
              child: Text(_loading ? 'Import en cours...' : "Lancer l'import",
                  style: const TextStyle(color: Colors.white,
                      fontWeight: FontWeight.w800, fontSize: 13.5)),
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Center(
        child: TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer', style: TextStyle(color: _kSlate500)),
        ),
      ),
    ];
  }

  Widget _previewRow(Map<String, dynamic> r) {
    final bool valid = r['isValid'] == true;
    final List<String> errors = (r['errors'] is List)
        ? (r['errors'] as List).map((dynamic e) => '$e').toList()
        : const <String>[];
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: valid ? Colors.white : _kAmber50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: valid ? HelmPalette.borderLight : _kAmber200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Ligne ${r['rowIndex']} · '
                  '${('${r['lastName'] ?? ''} ${r['firstName'] ?? ''}'.trim().isEmpty ? '—' : '${r['lastName'] ?? ''} ${r['firstName'] ?? ''}'.trim())}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12,
                      fontWeight: FontWeight.w800, color: _kSlate900),
                ),
              ),
              Icon(
                valid ? Icons.check_circle_outline : Icons.error_outline,
                size: 15,
                color: valid ? _kEmerald700 : _kAmber700,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${r['academicYearLabel'] ?? '—'} · dû ${_money(r['totalDue'])} · '
            'payé ${_money(r['totalPaid'])}',
            style: const TextStyle(fontSize: 11, color: _kSlate600),
          ),
          if (errors.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                errors.join(' · '),
                style: const TextStyle(fontSize: 10.5, color: _kRose600),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildDone() {
    final int created = (_runResult?['created'] ?? 0) is num
        ? (_runResult?['created'] as num).toInt()
        : 0;
    final int errors = (_runResult?['errors'] ?? 0) is num
        ? (_runResult?['errors'] as num).toInt()
        : 0;
    final int totalRows = (_runResult?['totalRows'] ?? 0) is num
        ? (_runResult?['totalRows'] as num).toInt()
        : 0;
    return <Widget>[
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: errors > 0 ? _kAmber50 : _kSlate100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: errors > 0 ? _kAmber200 : HelmPalette.borderLight),
        ),
        child: Column(
          children: <Widget>[
            Icon(
              errors > 0 ? Icons.warning_amber_outlined : Icons.check_circle_outline,
              size: 40,
              color: errors > 0 ? _kAmber700 : _kEmerald700,
            ),
            const SizedBox(height: 8),
            Text(
              errors > 0 ? 'Import terminé avec erreurs' : 'Import terminé',
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800,
                  color: errors > 0 ? _kAmber800 : _kEmerald700),
            ),
            const SizedBox(height: 4),
            Text(
              '$totalRows ligne(s) traitée(s), $created arriéré(s) créé(s), '
              '$errors échec(s).',
              style: const TextStyle(fontSize: 12.5, color: _kSlate600),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Material(
        color: HelmPalette.navySite,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context).pop(),
          child: const Padding(
            padding: EdgeInsets.symmetric(vertical: 13),
            child: Center(
              child: Text('Terminer',
                  style: TextStyle(color: Colors.white,
                      fontWeight: FontWeight.w800, fontSize: 13.5)),
            ),
          ),
        ),
      ),
    ];
  }

  Future<void> _downloadTemplate() async {
    setState(() => _loading = true);
    final Uint8List? bytes = await widget.repo.downloadArrearsTemplate(widget.yearId);
    if (!mounted) return;
    setState(() => _loading = false);
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Erreur téléchargement template'),
          backgroundColor: Color(0xFFDC2626)));
      return;
    }
    try {
      final Directory dir = await getTemporaryDirectory();
      final File file = File('${dir.path}/template-import-arrieres-academia-helm.xlsx');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles(<XFile>[XFile(file.path)],
          text: "Template d'import des arriérés — Academia Helm");
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Impossible de préparer le fichier : $e'),
            backgroundColor: const Color(0xFFDC2626)));
      }
    }
  }

  Future<void> _pickFile() async {
    try {
      // ⭐ file_picker 13 — API statique, retour non-nullable List<PlatformFile>
      //    (annulation = liste vide) ; octets via readAsBytes() (couvre chemin
      //    local ET URI sans chemin — les getters .bytes/.size n'existent plus).
      final List<PlatformFile> result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['xlsx', 'xls'],
      );
      if (result.isEmpty) return;
      final PlatformFile pf = result.single;
      String? path = pf.path;
      if ((path ?? '').isEmpty) path = pf.name;
      final List<int> bytes = await pf.readAsBytes();
      if (bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Fichier vide ou illisible.'),
              backgroundColor: Color(0xFFDC2626)));
        }
        return;
      }
      final String ext =
          (pf.extension ?? path?.split('.').last ?? 'xlsx').toLowerCase();
      final String mime = ext == 'xls'
          ? 'application/vnd.ms-excel'
          : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      if (!mounted) return;
      setState(() {
        _fileName = pf.name;
        _fileDataUrl = 'data:$mime;base64,${base64Encode(bytes)}';
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Sélection impossible : $e'),
            backgroundColor: const Color(0xFFDC2626)));
      }
    }
  }

  Future<void> _runPreview() async {
    if (_fileDataUrl == null) return;
    setState(() => _loading = true);
    try {
      final Map<String, dynamic> json =
          await widget.repo.importArrearsPreview(_fileDataUrl!);
      if (!mounted) return;
      setState(() {
        _totalRows = _toInt(json['totalRows']);
        _validRows = _toInt(json['validRows']);
        _invalidRows = _toInt(json['invalidRows']);
        _rows = (json['rows'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .toList() ??
            const <Map<String, dynamic>>[];
        _step = 'preview';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Erreur validation : ${e.toString().replaceFirst('Exception: ', '')}'),
          backgroundColor: const Color(0xFFDC2626)));
    }
  }

  Future<void> _runImport() async {
    if (_fileDataUrl == null) return;
    setState(() { _loading = true; _step = 'importing'; });
    try {
      final Map<String, dynamic> json =
          await widget.repo.importArrearsRun(_fileDataUrl!);
      if (!mounted) return;
      setState(() {
        _runResult = json;
        _step = 'done';
        _loading = false;
      });
      widget.onDone();
    } catch (e) {
      if (!mounted) return;
      setState(() { _step = 'preview'; _loading = false; });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Erreur import : ${e.toString().replaceFirst('Exception: ', '')}'),
          backgroundColor: const Color(0xFFDC2626)));
    }
  }

  int _toInt(dynamic v) => v is num ? v.toInt() : (int.tryParse('${v ?? ''}') ?? 0);
}

// ═══════════════════════════════════════════════════════════════════════════
// Champ texte générique
// ═══════════════════════════════════════════════════════════════════════════
class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.controller,
    required this.hint,
    this.maxLines = 1,
    this.keyboardType,
    this.onChanged,
    this.error,
  });

  final String label;
  final TextEditingController controller;
  final String hint;
  final int maxLines;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800,
              color: _kSlate600, letterSpacing: 0.5),
        ),
        const SizedBox(height: 5),
        TextField(
          controller: controller,
          maxLines: maxLines,
          keyboardType: keyboardType,
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hint,
            errorText: error,
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: HelmPalette.borderInput),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _kBlue600),
            ),
          ),
        ),
      ],
    );
  }
}

String _trimNum(double v) {
  final String s = v.toStringAsFixed(2);
  return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
}
