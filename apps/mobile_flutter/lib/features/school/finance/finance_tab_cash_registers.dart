// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Multi-caisses » — module Finances & Économat (mobile natif).
// Réplique de `CashRegistersContent.tsx` (web, 2 726 lignes) :
//   • Liste des caisses             → GET    /finance/cash-registers
//   • Détails d'une caisse          → GET    /finance/cash-registers/{id}
//   • Créer une caisse              → POST   /finance/cash-registers
//   • Modifier une caisse           → PATCH  /finance/cash-registers/{id}
//   • Archiver une caisse           → DELETE /finance/cash-registers/{id}
//   • Ouvrir la session             → POST   /finance/cash-registers/{id}/open
//   • Fermer la session             → POST   /finance/cash-registers/{id}/close
//   • Statistiques                  → GET    /finance/cash-registers/{id}/stats
//   • Transfert inter-caisses       → POST   /finance/cash-registers/transfer
//   • Historique des transferts     → GET    /finance/cash-registers/transfers?limit=100
//   • Tableau de bord caisses       → GET    /finance/cash-registers/dashboard?academicYearId=…
//   • Alerter le promoteur          → POST   /finance/cash-registers/dashboard
//   • Staff RH (responsables)       → GET    /hr/staff?category=ADMIN|SUPPORT
//   • Export PDF (par caisse/tout)  → GET    /finance/exports/cash-register(s)/pdf
// Exports : PDF serveur téléchargé puis partagé (feuille système) et Excel
// natif (syncfusion_flutter_xlsio — même contenu que exportAllCashRegisters
// ToExcel web) via finance_excel_exports.dart.
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_motion.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'finance_excel_exports.dart';
import 'finance_pdf_exports.dart';

final NumberFormat _nf = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_nf.format(v ?? 0)} F CFA';

// ── Parseurs tolérants (JSON null-safe) ─────────────────────────────────────
double _m(dynamic v) =>
    v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);
int _i(dynamic v) => v is num ? v.toInt() : (int.tryParse('${v ?? ''}') ?? 0);
String _s(dynamic v, [String fb = '']) => (v == null || '$v' == 'null') ? fb : '$v';
bool _b(dynamic v) => v == true;
List<dynamic> _list(dynamic v) => v is List ? v : const <dynamic>[];
Map<String, dynamic> _map(dynamic v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};

DateTime? _dt(dynamic v) => v == null ? null : DateTime.tryParse('$v');

String _fmtTime(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
String _fmtShort(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${(d.year % 100).toString().padLeft(2, '0')}';
String _fmtDateTime(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} ${_fmtTime(d)}';

// ── Couleurs Tailwind du web recopiées ──────────────────────────────────────
const Color _kSlate200 = Color(0xFFE2E8F0);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate300 = Color(0xFFCBD5E1);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate900 = Color(0xFF0F172A);
const Color _kIndigo600 = Color(0xFF4F46E5);
const Color _kIndigo700 = Color(0xFF4338CA);
const Color _kIndigo900 = Color(0xFF312E81);
const Color _kIndigo100 = Color(0xFFE0E7FF);
const Color _kIndigo50 = Color(0xFFEEF2FF);
const Color _kEmerald600 = Color(0xFF059669);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kEmerald50 = Color(0xFFECFDF5);
const Color _kEmerald100 = Color(0xFFD1FAE5);
const Color _kEmerald400 = Color(0xFF34D399);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kRose700 = Color(0xFFBE123C);
const Color _kRose50 = Color(0xFFFFF1F2);
const Color _kRose100 = Color(0xFFFFE4E6);
const Color _kRose200 = Color(0xFFFECDD3);
const Color _kRose300 = Color(0xFFFDA4AF);
const Color _kAmber600 = Color(0xFFD97706);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber800 = Color(0xFF92400E);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kAmber100 = Color(0xFFFEF3C7);
const Color _kAmber200 = Color(0xFFFDE68A);
const Color _kBlue600 = HelmPalette.navy600;
const Color _kBlue700 = HelmPalette.navy700;
const Color _kBlue50 = Color(0xFFEFF6FF);
const Color _kViolet700 = Color(0xFF6D28D9);
const Color _kViolet50 = Color(0xFFF5F3FF);
const Color _kViolet100 = Color(0xFFEDE9FE);
const Color _kOrange700 = Color(0xFFC2410C);
const Color _kOrange50 = Color(0xFFFFF7ED);
const Color _kEmerald500Bar = Color(0xFF10B981);
const Color _kRose500Bar = Color(0xFFEF4444);
const Color _kRed600 = Color(0xFFDC2626);
const Color _kRed700 = Color(0xFFB91C1C);
const Color _kTeal50 = Color(0xFFF0FDFA);
const Color _kTeal200 = Color(0xFF99F6E4);

// Couleurs du cycle des caisses secondaires (web : CAISSE_COLORS).
class _CaisseColor {
  const _CaisseColor(this.start, this.end, this.text);
  final Color start;
  final Color end;
  final Color text;
}

const List<_CaisseColor> _caisseColors = <_CaisseColor>[
  _CaisseColor(Color(0xFF3B82F6), Color(0xFF06B6D4), _kBlue600),
  _CaisseColor(Color(0xFFA855F7), Color(0xFFEC4899), Color(0xFF9333EA)),
  _CaisseColor(Color(0xFFF59E0B), Color(0xFFF97316), _kAmber600),
  _CaisseColor(Color(0xFF10B981), Color(0xFF14B8A6), _kEmerald600),
  _CaisseColor(Color(0xFFF43F5E), Color(0xFFEF4444), _kRose600),
  _CaisseColor(Color(0xFF6366F1), Color(0xFF8B5CF6), _kIndigo600),
];

// Couleurs du camembert web (répartition du solde).
const List<Color> _pieColors = <Color>[
  Color(0xFF6366F1), Color(0xFF10B981), Color(0xFFF59E0B),
  Color(0xFFEF4444), Color(0xFF8B5CF6), Color(0xFF06B6D4),
];

// ── Libellés FR des types de frais (transferts d'allocation automatique) ───
const Map<String, String> _feeTypeLabels = <String, String>{
  'INSCRIPTION': "Frais d'inscription",
  'REINSCRIPTION': 'Frais de réinscription',
  'TUITION': 'Scolarité',
  'CANTEEN': 'Cantine',
  'EXAMEN': 'Examen',
  'TRANSPORT': 'Transport',
  'OTHER': 'Autres frais',
};

String? _extractFeeType(String? reference) {
  if (reference == null) return null;
  final RegExpMatch? match =
      RegExp(r'^AUTO-[a-f0-9]{8}-(.+)$', caseSensitive: false).firstMatch(reference);
  return match?.group(1);
}

String _feeTypeLabel(String? feeType) {
  if (feeType == null) return 'Allocation';
  return _feeTypeLabels[feeType] ?? feeType;
}

// ── Icône selon le code/nom de la caisse (mapping web getCaisseIcon) ───────
IconData _caisseIcon(FinanceCashRegistersRegister reg) {
  final String code = reg.code.toUpperCase();
  final String name = reg.name.toLowerCase();
  if (code == 'MAIN' || name.contains('principal') || name.contains('coffre')) {
    return Icons.diamond_outlined;
  }
  if (code == 'FONDE' ||
      name.contains('fondé') ||
      name.contains('promoteur') ||
      name.contains('fondateur')) {
    return Icons.workspace_premium;
  }
  if (code == 'ONLINE' ||
      name.contains('en ligne') ||
      name.contains('paiement en ligne')) {
    return Icons.credit_card;
  }
  if (code == 'TONTINE' ||
      name.contains('tontine') ||
      name.contains('épargne') ||
      name.contains('epargne')) {
    return Icons.savings;
  }
  if (code == 'ACCUEIL' ||
      name.contains('accueil') ||
      name.contains('secrétariat') ||
      name.contains('secretariat')) {
    return Icons.groups;
  }
  if (code == 'CANTEEN' || name.contains('cantine') || name.contains('réfectoire')) {
    return Icons.local_cafe;
  }
  if (code == 'MOBILE' ||
      name.contains('mobile') ||
      name.contains('cellulaire') ||
      name.contains('terrain')) {
    return Icons.smartphone;
  }
  if (code == 'COMPTA' || name.contains('comptab') || name.contains('compte')) {
    return Icons.calculate;
  }
  if (code == 'ECO' || name.contains('économ') || name.contains('economs') || name.contains('magasin')) {
    return Icons.inventory_2;
  }
  if (code == 'EXAMEN' || name.contains('examen') || name.contains('concours')) {
    return Icons.school;
  }
  if (code == 'TRANSPORT' || name.contains('transport')) {
    return Icons.local_shipping;
  }
  if (code == 'ACTIVITES' || name.contains('activit') || name.contains('parascolaire')) {
    return Icons.menu_book;
  }
  if (code == 'BANQUE' || name.contains('banque') || name.contains('bank')) {
    return Icons.account_balance;
  }
  if (name.contains('shop') || name.contains('boutique')) {
    return Icons.storefront;
  }
  if (name.contains('bureau')) return Icons.apartment;
  return Icons.account_balance_wallet;
}

// ── Caisses prédéfinies (web : PREDEFINED_CAISSES, 15 entrées) ─────────────
class _PredefCaisse {
  const _PredefCaisse(this.name, this.code, this.location, this.description);
  final String name;
  final String code;
  final String location;
  final String description;
}

const List<_PredefCaisse> _predefinedCaisses = <_PredefCaisse>[
  _PredefCaisse('Caisse principale', 'MAIN', 'Bureau de la Direction',
      "Coffre-fort principal de l'établissement — toutes les recettes y sont consolidées."),
  _PredefCaisse("Caisse d'accueil", 'ACCUEIL', "Bureau d'accueil",
      'Caisse du secrétariat pour les paiements courants (inscriptions, frais divers).'),
  _PredefCaisse('Caisse boutique', 'BOUTIQUE', 'Boutique / Économat',
      'Caisse dédiée aux ventes de la boutique (uniformes, tenues, fournitures).'),
  _PredefCaisse('Caisse bibliothèque', 'BIBLIO', 'Bibliothèque / CDI',
      'Caisse dédiée aux prêts, amendes et ventes de la bibliothèque.'),
  _PredefCaisse('Caisse cantine', 'CANTEEN', 'Réfectoire / Cantine',
      'Caisse dédiée à la collecte des frais de cantine et snack.'),
  _PredefCaisse('Caisse mobile', 'MOBILE', 'Mobile / Terrain',
      'Caisse mobile pour les encaissements sur le terrain (événements, sorties).'),
  _PredefCaisse('Caisse comptabilité', 'COMPTA', 'Service comptabilité',
      'Caisse du service comptable pour les virements et dépenses.'),
  _PredefCaisse('Caisse economat', 'ECO', 'Économat / Magasin',
      "Caisse de l'économat pour les achats et approvisionnements."),
  _PredefCaisse('Caisse examen', 'EXAMEN', 'Salle des examens',
      "Caisse dédiée aux frais d'examens et concours."),
  _PredefCaisse('Caisse fondé', 'FONDE', 'Bureau du promoteur',
      'Caisse du promoteur/fondateur pour les paiements directs (frais envoyés directement au promoteur).'),
  _PredefCaisse('Caisse transport', 'TRANSPORT', 'Service transport',
      'Caisse pour la collecte des frais de transport scolaire.'),
  _PredefCaisse('Caisse activités', 'ACTIVITES', 'Service activités parascolaires',
      'Caisse pour les activités parascolaires, sorties et événements.'),
  _PredefCaisse('Caisse banque', 'BANQUE', 'Banque partenaire',
      "Caisse de liaison avec le compte bancaire de l'établissement."),
  _PredefCaisse('Caisse Tontine / Épargne', 'TONTINE', 'Coffre-fort / Banque',
      "Caisse d'épargne isolée pour constituer une réserve financière. Les cotisations (transferts entrants) augmentent l'épargne, les retraits (transferts sortants) la diminuent. Le solde représente l'épargne cumulée de l'établissement."),
  _PredefCaisse('Caisse Paiements en Ligne', 'ONLINE', 'En ligne',
      'Caisse virtuelle pour les paiements Fedapay et FedaPay (Mobile Money, carte bancaire). Créée automatiquement au premier paiement en ligne.'),
];

// ═══════════════════════════════════════════════════════════════════════════
// Modèles
// ═══════════════════════════════════════════════════════════════════════════
class FinanceCashRegistersUser {
  const FinanceCashRegistersUser({
    required this.id,
    required this.firstName,
    required this.lastName,
  });

  final String id;
  final String firstName;
  final String lastName;

  String get fullName => '$firstName $lastName'.trim();

  factory FinanceCashRegistersUser.fromJson(Map<String, dynamic> json) {
    return FinanceCashRegistersUser(
      id: _s(json['id']),
      firstName: _s(json['firstName']),
      lastName: _s(json['lastName']),
    );
  }
}

class FinanceCashRegistersTransfer {
  const FinanceCashRegistersTransfer({
    required this.id,
    required this.fromCashRegisterId,
    required this.toCashRegisterId,
    required this.fromCode,
    required this.fromName,
    required this.toCode,
    required this.toName,
    required this.amount,
    required this.note,
    required this.reference,
    required this.status,
    required this.createdAt,
  });

  final String id;
  final String fromCashRegisterId;
  final String toCashRegisterId;
  final String fromCode;
  final String fromName;
  final String toCode;
  final String toName;
  final double amount;
  final String note;
  final String reference;
  final String status; // COMPLETED | AUTO_ALLOCATION
  final DateTime? createdAt;

  bool get isAuto => status == 'AUTO_ALLOCATION';

  factory FinanceCashRegistersTransfer.fromJson(Map<String, dynamic> json) {
    return FinanceCashRegistersTransfer(
      id: _s(json['id']),
      fromCashRegisterId: _s(json['fromCashRegisterId']),
      toCashRegisterId: _s(json['toCashRegisterId']),
      fromCode: _s(json['fromCode']),
      fromName: _s(json['fromName']),
      toCode: _s(json['toCode']),
      toName: _s(json['toName']),
      amount: _m(json['amount']),
      note: _s(json['note']),
      reference: _s(json['reference']),
      status: _s(json['status']),
      createdAt: _dt(json['createdAt']),
    );
  }
}

class FinanceCashRegistersTx {
  const FinanceCashRegistersTx({
    required this.id,
    required this.amount,
    required this.paymentMethod,
    required this.receiptNumber,
    required this.createdAt,
    required this.studentName,
    required this.linkedTransfers,
  });

  final String id;
  final double amount;
  final String paymentMethod;
  final String receiptNumber;
  final DateTime? createdAt;
  final String studentName;
  final List<FinanceCashRegistersTransfer> linkedTransfers;

  factory FinanceCashRegistersTx.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> account = _map(json['studentAccount']);
    final Map<String, dynamic> student = _map(account['student']);
    return FinanceCashRegistersTx(
      id: _s(json['id']),
      amount: _m(json['amount']),
      paymentMethod: _s(json['paymentMethod']),
      receiptNumber: _s(json['receiptNumber']),
      createdAt: _dt(json['createdAt']),
      studentName: student.isEmpty
          ? ''
          : '${_s(student['lastName'])} ${_s(student['firstName'])}'.trim(),
      linkedTransfers: _list(json['linkedTransfers'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceCashRegistersTransfer.fromJson)
          .toList(),
    );
  }
}

class FinanceCashRegistersExpenseDebit {
  const FinanceCashRegistersExpenseDebit({
    required this.id,
    required this.amount,
    required this.description,
    required this.category,
    required this.approvedAt,
  });

  final String id;
  final double amount;
  final String description;
  final String category;
  final DateTime? approvedAt;

  factory FinanceCashRegistersExpenseDebit.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cat = _map(json['category']);
    return FinanceCashRegistersExpenseDebit(
      id: _s(json['id']),
      amount: _m(json['amount']),
      description: _s(json['description']),
      category: cat.isEmpty ? '' : _s(cat['name']),
      approvedAt: _dt(json['approvedAt']),
    );
  }
}

class FinanceCashRegistersRegister {
  const FinanceCashRegistersRegister({
    required this.id,
    required this.code,
    required this.name,
    required this.description,
    required this.location,
    required this.openingBalance,
    required this.currentBalance,
    required this.isOpen,
    required this.isActive,
    required this.openedAt,
    required this.closedAt,
    required this.createdAt,
    required this.responsibleUser,
    required this.openedBy,
    required this.closedBy,
    required this.responsibleUserId,
    required this.txCount,
    required this.transactions,
    required this.incomingTransfers,
    required this.outgoingTransfers,
    required this.expenseDebits,
    required this.bankName,
    required this.bankAccountNumber,
    required this.bankIBAN,
    required this.bankBranch,
    required this.bankAccountType,
    required this.bankContact,
  });

  final String id;
  final String code;
  final String name;
  final String description;
  final String location;
  final double openingBalance;
  final double currentBalance;
  final bool isOpen;
  final bool isActive;
  final DateTime? openedAt;
  final DateTime? closedAt;
  final DateTime? createdAt;
  final FinanceCashRegistersUser? responsibleUser;
  final FinanceCashRegistersUser? openedBy;
  final FinanceCashRegistersUser? closedBy;
  final String responsibleUserId;
  final int txCount;
  final List<FinanceCashRegistersTx> transactions;
  final List<FinanceCashRegistersTransfer> incomingTransfers;
  final List<FinanceCashRegistersTransfer> outgoingTransfers;
  final List<FinanceCashRegistersExpenseDebit> expenseDebits;
  final String bankName;
  final String bankAccountNumber;
  final String bankIBAN;
  final String bankBranch;
  final String bankAccountType;
  final String bankContact;

  bool get isBank =>
      name.toLowerCase().contains('banque') || code.toUpperCase() == 'BANQUE';

  factory FinanceCashRegistersRegister.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> count = _map(json['_count']);
    FinanceCashRegistersUser? user(dynamic v) => v is Map<String, dynamic>
        ? FinanceCashRegistersUser.fromJson(v)
        : null;
    return FinanceCashRegistersRegister(
      id: _s(json['id']),
      code: _s(json['code']),
      name: _s(json['name']),
      description: _s(json['description']),
      location: _s(json['location']),
      openingBalance: _m(json['openingBalance']),
      currentBalance: _m(json['currentBalance']),
      isOpen: _b(json['isOpen']),
      isActive: _b(json['isActive']),
      openedAt: _dt(json['openedAt']),
      closedAt: _dt(json['closedAt']),
      createdAt: _dt(json['createdAt']),
      responsibleUser: user(json['responsibleUser']),
      openedBy: user(json['openedBy']),
      closedBy: user(json['closedBy']),
      responsibleUserId: _s(json['responsibleUserId']),
      txCount: _i(count['transactions']),
      transactions: _list(json['transactions'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceCashRegistersTx.fromJson)
          .toList(),
      incomingTransfers: _list(json['incomingTransfers'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceCashRegistersTransfer.fromJson)
          .toList(),
      outgoingTransfers: _list(json['outgoingTransfers'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceCashRegistersTransfer.fromJson)
          .toList(),
      expenseDebits: _list(json['expenseDebits'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceCashRegistersExpenseDebit.fromJson)
          .toList(),
      bankName: _s(json['bankName']),
      bankAccountNumber: _s(json['bankAccountNumber']),
      bankIBAN: _s(json['bankIBAN']),
      bankBranch: _s(json['bankBranch']),
      bankAccountType: _s(json['bankAccountType']),
      bankContact: _s(json['bankContact']),
    );
  }

  /// Copie avec solde courant mis à jour (après un transfert, comme le web
  /// qui recharge le panneau de détails sans recharger toute la liste).
  FinanceCashRegistersRegister copyWith({double? currentBalance}) {
    return FinanceCashRegistersRegister(
      id: id,
      code: code,
      name: name,
      description: description,
      location: location,
      openingBalance: openingBalance,
      currentBalance: currentBalance ?? this.currentBalance,
      isOpen: isOpen,
      isActive: isActive,
      openedAt: openedAt,
      closedAt: closedAt,
      createdAt: createdAt,
      responsibleUser: responsibleUser,
      openedBy: openedBy,
      closedBy: closedBy,
      responsibleUserId: responsibleUserId,
      txCount: txCount,
      transactions: transactions,
      incomingTransfers: incomingTransfers,
      outgoingTransfers: outgoingTransfers,
      expenseDebits: expenseDebits,
      bankName: bankName,
      bankAccountNumber: bankAccountNumber,
      bankIBAN: bankIBAN,
      bankBranch: bankBranch,
      bankAccountType: bankAccountType,
      bankContact: bankContact,
    );
  }
}

class FinanceCashRegistersStaff {
  const FinanceCashRegistersStaff({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.position,
    required this.employeeNumber,
  });

  final String id;
  final String firstName;
  final String lastName;
  final String position;
  final String employeeNumber;

  String get label {
    final String pos = position.isEmpty ? '' : ' — $position';
    final String num = employeeNumber.isEmpty ? '' : ' ($employeeNumber)';
    return '$firstName $lastName$pos$num';
  }

  factory FinanceCashRegistersStaff.fromJson(Map<String, dynamic> json) {
    return FinanceCashRegistersStaff(
      id: _s(json['id']),
      firstName: _s(json['firstName']),
      lastName: _s(json['lastName']),
      position: _s(json['position']),
      employeeNumber: _s(json['employeeNumber']),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes endpoints que le web
// ═══════════════════════════════════════════════════════════════════════════
class _Repo {
  _Repo(this._dio);

  final Dio _dio;

  Future<List<FinanceCashRegistersRegister>?> registers() async {
    final dynamic data = await _getRaw('/finance/cash-registers');
    if (data == null) return null;
    final List<dynamic> list = data is List ? data : const <dynamic>[];
    return list
        .whereType<Map<String, dynamic>>()
        .map(FinanceCashRegistersRegister.fromJson)
        .toList();
  }

  Future<FinanceCashRegistersRegister?> register(String id) async {
    final Map<String, dynamic>? data = await _get('/finance/cash-registers/$id');
    if (data == null) return null;
    final Map<String, dynamic> node = data['register'] is Map<String, dynamic>
        ? data['register'] as Map<String, dynamic>
        : data;
    if (node.isEmpty) return null;
    return FinanceCashRegistersRegister.fromJson(node);
  }

  Future<void> create(Map<String, dynamic> payload) async {
    try {
      await _dio.post<dynamic>('/finance/cash-registers', data: payload);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<void> update(String id, Map<String, dynamic> payload) async {
    try {
      await _dio.patch<dynamic>('/finance/cash-registers/$id', data: payload);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<void> archive(String id) async {
    try {
      await _dio.delete<dynamic>('/finance/cash-registers/$id');
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<void> open(String id) async {
    try {
      await _dio.post<dynamic>('/finance/cash-registers/$id/open',
          data: <String, dynamic>{});
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// Retourne la closure renvoyée par le serveur (hasDiscrepancy / discrepancy).
  Future<Map<String, dynamic>> close(String id, double? countedBalance) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/finance/cash-registers/$id/close',
        data: <String, dynamic>{
          if (countedBalance != null) 'countedBalance': countedBalance,
        },
      );
      return _map(res.data);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<Map<String, dynamic>?> stats(String id) async =>
      _get('/finance/cash-registers/$id/stats');

  /// Retourne {from, to} avec newBalance de chaque côté.
  Future<Map<String, dynamic>> transfer(
      String fromId, String toId, double amount, String? note) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/finance/cash-registers/transfer',
        data: <String, dynamic>{
          'fromId': fromId,
          'toId': toId,
          'amount': amount,
          if (note != null && note.isNotEmpty) 'note': note,
        },
      );
      return _map(res.data);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<List<FinanceCashRegistersTransfer>?> transfers() async {
    final dynamic data = await _getRaw(
      '/finance/cash-registers/transfers',
      query: <String, dynamic>{'limit': '100'},
    );
    if (data == null) return null;
    final List<dynamic> list = data is List ? data : const <dynamic>[];
    return list
        .whereType<Map<String, dynamic>>()
        .map(FinanceCashRegistersTransfer.fromJson)
        .toList();
  }

  Future<Map<String, dynamic>?> dashboard(String? academicYearId) =>
      _get('/finance/cash-registers/dashboard',
          query: <String, dynamic>{'academicYearId': academicYearId});

  /// Alerte promoteur pour une caisse en solde négatif.
  Future<Map<String, dynamic>> alertPromoter(
      String cashRegisterId, double balance) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/finance/cash-registers/dashboard',
        data: <String, dynamic>{
          'action': 'alert_promoter',
          'cashRegisterId': cashRegisterId,
          'balance': balance,
        },
      );
      return _map(res.data);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<List<FinanceCashRegistersStaff>?> staff(String category) async {
    final dynamic data = await _getRaw('/hr/staff',
        query: <String, dynamic>{'category': category});
    if (data == null) return const <FinanceCashRegistersStaff>[];
    final List<dynamic> list =
        data is List ? data : (data is Map ? _list(data['data']) : const <dynamic>[]);
    return list
        .whereType<Map<String, dynamic>>()
        .map(FinanceCashRegistersStaff.fromJson)
        .toList();
  }

  /// Export PDF serveur (flux binaire téléchargé puis partagé sur mobile) —
  /// même appel que le web, avec le nom de fichier du Content-Disposition.
  Future<(Uint8List, String)?> exportPdfBytes(
      String path, Map<String, dynamic> query) async {
    try {
      final Response<List<int>> res = await _dio.get<List<int>>(
        path,
        queryParameters: _clean(query),
        options: Options(responseType: ResponseType.bytes),
      );
      final List<int>? data = res.data;
      if (data == null || data.isEmpty) return null;
      return (
        Uint8List.fromList(data),
        ExportService.fileNameFromHeaders(res.headers, 'caisses.pdf'),
      );
    } on DioException {
      return null;
    }
  }

  /// Année académique active de secours.
  Future<String?> currentYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node = data['year'] is Map<String, dynamic>
        ? data['year'] as Map<String, dynamic>
        : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        path,
        queryParameters: _clean(query),
      );
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Onglet public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceCashRegistersTab extends ConsumerStatefulWidget {
  const FinanceCashRegistersTab({super.key});

  @override
  ConsumerState<FinanceCashRegistersTab> createState() =>
      _FinanceCashRegistersTabState();
}

class _FinanceCashRegistersTabState
    extends ConsumerState<FinanceCashRegistersTab> {
  late final _Repo _repo = _Repo(ref.read(apiClientProvider).dio);

  bool _loading = true;
  bool _error = false;
  List<FinanceCashRegistersRegister> _registers =
      const <FinanceCashRegistersRegister>[];
  String _activeTab = 'dashboard'; // dashboard | caisses | historique
  FinanceCashRegistersRegister? _selected;
  List<FinanceCashRegistersTransfer> _transfers = const <FinanceCashRegistersTransfer>[];
  bool _transfersLoading = false;
  Map<String, dynamic> _dashboard = const <String, dynamic>{};
  bool _dashboardLoading = false;
  List<FinanceCashRegistersStaff> _staff = const <FinanceCashRegistersStaff>[];
  String _txFilter = 'all'; // all | encaissements | depenses
  bool _busy = false;
  String? _yearId;

  @override
  void initState() {
    super.initState();
    _load();
    _loadStaff();
    // Onglet par défaut = Tableau de bord (chargé au montage, comme le web).
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDashboard());
  }

  Future<void> _resolveYear() async {
    String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      yearId = await _repo.currentYearId();
    }
    _yearId = yearId;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    // ⭐ 2026-12-12 — resolveYear + caisses en PARALLÈLE (registers() ne
    //    dépend pas de l'année) : la liste s'affiche plus vite.
    final (_, List<FinanceCashRegistersRegister>? list) = await (
      _resolveYear(),
      _repo.registers(),
    ).wait;
    if (!mounted) return;
    setState(() {
      _registers = list ?? const <FinanceCashRegistersRegister>[];
      _loading = false;
      _error = list == null;
      // Synchroniser la caisse sélectionnée avec les données fraîches.
      final FinanceCashRegistersRegister? sel = _selected;
      if (sel != null) {
        _selected = _findById(sel.id);
      }
    });
  }

  FinanceCashRegistersRegister? _findById(String id) {
    for (final FinanceCashRegistersRegister r in _registers) {
      if (r.id == id) return r;
    }
    return null;
  }

  Future<void> _loadStaff() async {
    // ⭐ 2026-12-12 — les deux rôles en PARALLÈLE (Future.wait) au lieu de
    //    deux awaits séquentiels.
    final (List<FinanceCashRegistersStaff>? admin,
            List<FinanceCashRegistersStaff>? support) =
        await (
      _repo.staff('ADMIN'),
      _repo.staff('SUPPORT'),
    ).wait;
    if (!mounted) return;
    setState(() {
      _staff = <FinanceCashRegistersStaff>[
        ...admin ?? const <FinanceCashRegistersStaff>[],
        ...support ?? const <FinanceCashRegistersStaff>[],
      ];
    });
  }

  Future<void> _loadTransfers() async {
    setState(() => _transfersLoading = true);
    final List<FinanceCashRegistersTransfer>? list = await _repo.transfers();
    if (!mounted) return;
    setState(() {
      _transfers = list ?? const <FinanceCashRegistersTransfer>[];
      _transfersLoading = false;
    });
  }

  Future<void> _loadDashboard() async {
    setState(() => _dashboardLoading = true);
    final Map<String, dynamic>? data = await _repo.dashboard(_yearId);
    if (!mounted) return;
    setState(() {
      _dashboard = data ?? const <String, dynamic>{};
      _dashboardLoading = false;
    });
  }

  void _toast(String title, {String? detail, bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          detail == null || detail.isEmpty ? title : '$title $detail',
        ),
        backgroundColor: error ? _kRed600 : HelmPalette.navySite,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  // ── Sélection d'une caisse (détails complets pour les secondaires, comme
  //    le web ; le coffre-fort est affiché directement) ─────────────────────
  Future<void> _select(FinanceCashRegistersRegister reg,
      {bool fetchDetails = true}) async {
    setState(() {
      _selected = reg;
      _txFilter = 'all';
    });
    _loadTransfers();
    if (!fetchDetails) return;
    final FinanceCashRegistersRegister? details = await _repo.register(reg.id);
    if (!mounted) return;
    setState(() {
      if (details != null && _selected?.id == reg.id) _selected = details;
    });
  }

  // ── Actions ────────────────────────────────────────────────────────────────
  Future<void> _openRegister(FinanceCashRegistersRegister reg) async {
    setState(() => _busy = true);
    try {
      await _repo.open(reg.id);
      if (!mounted) return;
      _toast('🔓 Caisse ouverte', detail: '${reg.code} - ${reg.name}');
      await _load();
    } on ApiException catch (e) {
      if (mounted) _toast('Erreur', detail: e.message, error: true);
    } catch (_) {
      if (mounted) _toast('Erreur', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _closeRegister(FinanceCashRegistersRegister reg) async {
    final double? counted = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _CloseSheet(register: reg),
    );
    if (counted == null) return;
    setState(() => _busy = true);
    try {
      final Map<String, dynamic> result = await _repo.close(reg.id, counted);
      final Map<String, dynamic> closure = _map(result['closure']);
      if (!mounted) return;
      if (_b(closure['hasDiscrepancy'])) {
        _toast('⚠️ Écart détecté',
            detail: 'Écart de ${_money(_m(closure['discrepancy']))}',
            error: true);
      } else {
        _toast('🔒 Caisse fermée');
      }
      await _load();
    } on ApiException catch (e) {
      if (mounted) _toast('Erreur', detail: e.message, error: true);
    } catch (_) {
      if (mounted) _toast('Erreur', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _archiveRegister(FinanceCashRegistersRegister reg) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Archiver la caisse'),
        content: Text(
          'La caisse "${reg.code} - ${reg.name}" sera archivée. Elle ne pourra plus être utilisée.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kRed600),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Archiver'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await _repo.archive(reg.id);
      if (!mounted) return;
      _toast('📦 Caisse archivée');
      if (_selected?.id == reg.id) setState(() => _selected = null);
      await _load();
    } on ApiException catch (e) {
      if (mounted) _toast('Erreur', detail: e.message, error: true);
    } catch (_) {
      if (mounted) _toast('Erreur', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showStats(FinanceCashRegistersRegister reg) async {
    final Map<String, dynamic>? stats = await _repo.stats(reg.id);
    if (!mounted) return;
    if (stats == null) {
      _toast('Erreur', detail: 'Impossible de charger les statistiques', error: true);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _StatsSheet(code: reg.code, name: reg.name, stats: stats),
    );
  }

  Future<void> _createRegister(Map<String, dynamic> payload) async {
    try {
      await _repo.create(payload);
      if (!mounted) return;
      Navigator.of(context).pop();
      _toast('✅ Caisse créée',
          detail: '${payload['code']} - ${payload['name']}');
      _load();
    } on ApiException catch (e) {
      if (mounted) _toast('Erreur', detail: e.message, error: true);
    } catch (_) {
      if (mounted) _toast('Erreur', error: true);
    }
  }

  Future<void> _updateRegister(
      FinanceCashRegistersRegister reg, Map<String, dynamic> payload) async {
    try {
      await _repo.update(reg.id, payload);
      if (!mounted) return;
      Navigator.of(context).pop();
      _toast('✅ Caisse mise à jour',
          detail: 'Les modifications ont été enregistrées.');
      _load();
    } on ApiException catch (e) {
      if (mounted) _toast('Erreur', detail: e.message, error: true);
    } catch (_) {
      if (mounted) _toast('Erreur', error: true);
    }
  }

  void _openTransferSheet({FinanceCashRegistersRegister? from}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _TransferSheet(
        registers: _registers,
        initialFromId: from?.id ?? '',
        onSubmit: _doTransfer,
      ),
    );
  }

  Future<void> _doTransfer(
      String fromId, String toId, double amount, String note) async {
    setState(() => _busy = true);
    try {
      final Map<String, dynamic> result =
          await _repo.transfer(fromId, toId, amount, note);
      final Map<String, dynamic> from = _map(result['from']);
      final Map<String, dynamic> to = _map(result['to']);
      if (!mounted) return;
      Navigator.of(context).pop();
      _toast('✅ Transfert réussi',
          detail:
              '${_money(amount)} transférés de ${_s(from['code'], '?')} vers ${_s(to['code'], '?')}');
      _load();
      _loadTransfers();
      final FinanceCashRegistersRegister? sel = _selected;
      if (sel != null) {
        final String updatedId = from.isNotEmpty && _s(from['id']) == sel.id
            ? _s(from['id'])
            : (_s(to['id']) == sel.id ? _s(to['id']) : '');
        if (updatedId == sel.id) {
          final double newBalance =
              _m(from['id'] == sel.id ? from['newBalance'] : to['newBalance']);
          setState(() => _selected = sel.copyWith(currentBalance: newBalance));
        }
      }
    } on ApiException catch (e) {
      if (mounted) {
        _toast('Erreur', detail: e.message, error: true);
      }
    } catch (_) {
      if (mounted) _toast('Erreur', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // Cotisation épargne : créer la caisse TONTINE si absente (comme le web).
  Future<void> _cotiserEpargne(FinanceCashRegistersRegister reg) async {
    FinanceCashRegistersRegister? tontine;
    for (final FinanceCashRegistersRegister r in _registers) {
      if (r.code == 'TONTINE') tontine = r;
    }
    if (tontine == null) {
      setState(() => _busy = true);
      try {
        await _repo.create(<String, dynamic>{
          'code': 'TONTINE',
          'name': 'Caisse Tontine / Épargne',
          'description':
              "Caisse d'épargne isolée pour constituer une réserve financière.",
          'location': 'Coffre-fort / Banque',
          'openingBalance': 0,
        });
        final List<FinanceCashRegistersRegister>? refreshed =
            await _repo.registers();
        if (!mounted) return;
        setState(() {
          _registers = refreshed ?? _registers;
          for (final FinanceCashRegistersRegister r in _registers) {
            if (r.code == 'TONTINE') tontine = r;
          }
        });
      } on ApiException catch (e) {
        if (mounted) {
          _toast('Erreur',
              detail: 'Impossible de créer la caisse Tontine: ${e.message}',
              error: true);
        }
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    if (tontine == null) {
      if (mounted) _toast('Erreur', detail: 'Caisse Tontine introuvable.', error: true);
      return;
    }
    _openTransferSheetWith(from: reg, to: tontine!, note: "Cotisation vers l'épargne tontine");
  }

  void _retraitEpargne(FinanceCashRegistersRegister reg) {
    FinanceCashRegistersRegister? main;
    for (final FinanceCashRegistersRegister r in _registers) {
      if (r.code == 'MAIN' && r.isOpen) main = r;
    }
    if (main == null) {
      _toast('Erreur',
          detail: 'Aucune caisse principale (MAIN) ouverte pour le retrait.',
          error: true);
      return;
    }
    _openTransferSheetWith(from: reg, to: main, note: "Retrait depuis l'épargne tontine");
  }

  void _openTransferSheetWith({
    required FinanceCashRegistersRegister from,
    required FinanceCashRegistersRegister to,
    required String note,
  }) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _TransferSheet(
        registers: _registers,
        initialFromId: from.id,
        initialToId: to.id,
        initialNote: note,
        onSubmit: _doTransfer,
      ),
    );
  }

  // Alerte promoteur (caisse en solde négatif) — POST dashboard action.
  Future<void> _alertPromoter(FinanceCashRegistersRegister reg) async {
    try {
      final Map<String, dynamic> payload =
          await _repo.alertPromoter(reg.id, reg.currentBalance);
      if (!mounted) return;
      if (_b(payload['success'])) {
        _toast('✅ Alerte envoyée',
            detail: _s(payload['message'], 'Le promoteur a été notifié.'));
      } else {
        _toast('Alerte non envoyée',
            detail: _s(payload['message'], "Échec de l'envoi"), error: true);
      }
    } on ApiException catch (e) {
      if (mounted) _toast('Erreur', detail: e.message, error: true);
    } catch (_) {
      if (mounted) _toast('Erreur', error: true);
    }
  }

  // Export PDF — téléchargement réel (octets écrits dans Téléchargements,
  // ⭐ 2026-12-14 : plus de feuille de partage pour les générations).
  Future<void> _exportPdf({bool all = false}) async {
    final FinanceCashRegistersRegister? sel = _selected;
    if (!all && sel == null) return;
    await ExportService.runWithLoader(context, 'Génération du PDF…',
        'Enregistré dans Téléchargements.', () async {
      final (Uint8List, String)? res = all
          ? await _repo.exportPdfBytes('/finance/exports/cash-registers/pdf',
              const <String, dynamic>{})
          : await _repo.exportPdfBytes('/finance/exports/cash-register/pdf',
              <String, dynamic>{'registerId': sel!.id});
      if (res == null) return false;
      return ExportService.saveToDownloads(
        bytes: res.$1,
        fileName: res.$2,
      );
    });
  }

  // Export Excel natif — même contenu que exportAllCashRegistersToExcel web
  // (synthèse des caisses + une feuille de transactions par caisse).
  Future<void> _exportExcel() async {
    if (_registers.isEmpty) return;
    await ExportService.runWithLoader(context, 'Génération du classeur Excel…',
        'Enregistré dans Téléchargements.', () async {
      final Map<String,
              List<({DateTime? date, String receipt, String student, num amount,
                  String method})>> txs = <String,
          List<({DateTime? date, String receipt, String student, num amount,
              String method})>>{};
      for (final FinanceCashRegistersRegister r in _registers) {
        txs[r.code] = r.transactions
            .map((FinanceCashRegistersTx t) => (
                  date: t.createdAt,
                  receipt: t.receiptNumber.isEmpty ? '—' : t.receiptNumber,
                  student: t.studentName.isEmpty ? '—' : t.studentName,
                  amount: t.amount,
                  method: t.paymentMethod.isEmpty ? '—' : t.paymentMethod,
                ))
            .toList();
      }
      return FinanceExcelExports.cashRegisters(
        registers: _registers
            .map((FinanceCashRegistersRegister r) => (
                  code: r.code,
                  nom: r.name,
                  responsable: r.responsibleUser != null
                      ? '${r.responsibleUser!.firstName} ${r.responsibleUser!.lastName}'
                          .trim()
                      : '—',
                  statut: r.isOpen ? 'Ouverte' : 'Fermée',
                  opening: r.openingBalance,
                  balance: r.currentBalance,
                  txCount: r.txCount,
                ))
            .toList(),
        transactionsByRegister: txs,
      );
    });
  }

  // ── Export PDF natif (miroir exportAllCashRegistersToPdf web) ────────────
  Future<void> _exportRegistersPdf() async {
    if (_registers.isEmpty) return;
    await ExportService.runWithLoader(context, 'Génération du PDF…',
        'Enregistré dans Téléchargements.', () async {
      final Map<String,
              List<({DateTime? date, String receipt, String student, num amount,
                  String method})>> txs = <String,
          List<({DateTime? date, String receipt, String student, num amount,
              String method})>>{};
      for (final FinanceCashRegistersRegister r in _registers) {
        txs[r.code] = r.transactions
            .map((FinanceCashRegistersTx t) => (
                  date: t.createdAt,
                  receipt: t.receiptNumber.isEmpty ? '—' : t.receiptNumber,
                  student: t.studentName.isEmpty ? '—' : t.studentName,
                  amount: t.amount,
                  method: t.paymentMethod.isEmpty ? '—' : t.paymentMethod,
                ))
            .toList();
      }
      return FinancePdfExports.cashRegisters(
        registers: _registers
            .map((FinanceCashRegistersRegister r) => (
                  code: r.code,
                  nom: r.name,
                  responsable: r.responsibleUser != null
                      ? '${r.responsibleUser!.firstName} ${r.responsibleUser!.lastName}'
                          .trim()
                      : '—',
                  statut: r.isOpen ? 'Ouverte' : 'Fermée',
                  opening: r.openingBalance,
                  balance: r.currentBalance,
                  txCount: r.txCount,
                ))
            .toList(),
        transactionsByRegister: txs,
      );
    });
  }

  Future<void> _openCreateSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _CreateSheet(
        staff: _staff,
        onSubmit: _createRegister,
      ),
    );
  }

  Future<void> _openEditSheet() async {
    final FinanceCashRegistersRegister? reg = _selected;
    if (reg == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _EditSheet(
        register: reg,
        staff: _staff,
        onSubmit: (Map<String, dynamic> payload) => _updateRegister(reg, payload),
      ),
    );
  }

  // ── Statistiques globales (web : globalStats) ────────────────────────────
  double get _totalBalance => _registers.fold<double>(
      0, (double s, FinanceCashRegistersRegister r) => s + r.currentBalance);
  int get _openCount =>
      _registers.where((FinanceCashRegistersRegister r) => r.isOpen).length;
  int get _totalTransactions => _registers
      .fold<int>(0, (int s, FinanceCashRegistersRegister r) => s + r.txCount);
  int get _activeCount => _registers
      .where((FinanceCashRegistersRegister r) => r.isActive)
      .length;

  FinanceCashRegistersRegister? get _mainRegister {
    // ⭐ 2026-12-12 — UNIQUEMENT la caisse de code « MAIN » est la caisse
    //    principale. Avant, SANS caisse MAIN, `_registers.first` était
    //    consommée comme coffre-fort puis RETIRÉE de la grille
    //    (`_secondaryRegisters`) → une caisse disparaissait de l'onglet
    //    Caisses (« toutes les caisses ne s'affichent pas » — retour
    //    promoteur). Désormais : pas de MAIN → aucune carte coffre, la
    //    grille liste TOUTES les caisses.
    for (final FinanceCashRegistersRegister r in _registers) {
      if (r.code.toUpperCase() == 'MAIN') return r;
    }
    return null;
  }

  List<FinanceCashRegistersRegister> get _secondaryRegisters {
    final FinanceCashRegistersRegister? main = _mainRegister;
    if (main == null) return _registers;
    return _registers
        .where((FinanceCashRegistersRegister r) => r.id != main.id)
        .toList();
  }

  int _secondaryIndexOf(FinanceCashRegistersRegister reg) {
    final List<FinanceCashRegistersRegister> secondary = _secondaryRegisters;
    for (int i = 0; i < secondary.length; i++) {
      if (secondary[i].id == reg.id) return i;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildToolbar(),
            const SizedBox(height: 14),
            if (_loading) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 120, radius: 16),
              const SizedBox(height: 12),
              const ShimmerBox(width: double.infinity, height: 260, radius: 16),
            ] else if (_error) ...<Widget>[
              ErrorPanel(
                message: 'Impossible de charger les caisses.',
                onRetry: _load,
              ),
            ] else if (_registers.isEmpty) ...<Widget>[
              HelmCard(
                padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
                child: Column(
                  children: <Widget>[
                    const Icon(Icons.diamond_outlined,
                        size: 56, color: _kSlate300),
                    const SizedBox(height: 12),
                    const Text(
                      'Aucune caisse configurée',
                      style: TextStyle(fontSize: 14, color: _kSlate500),
                    ),
                    const SizedBox(height: 16),
                    GradientButton(
                      label: 'Créer le coffre-fort principal',
                      icon: Icons.add,
                      onPressed: _openCreateSheet,
                    ),
                  ],
                ),
              ),
            ] else ...<Widget>[
              _buildGlobalStats(),
              const SizedBox(height: 14),
              _buildTabs(),
              const SizedBox(height: 14),
              if (_activeTab == 'caisses') ..._buildCaissesTab(),
              if (_activeTab == 'historique') _buildHistoriqueTab(),
              if (_activeTab == 'dashboard') _buildDashboardTab(),
              if (_selected != null) ...<Widget>[
                const SizedBox(height: 14),
                _RegisterDetail(
                  register: _selected!,
                  transfers: _transfers,
                  txFilter: _txFilter,
                  busy: _busy,
                  mainRegister: _mainRegister,
                  secondaryIndex: _secondaryIndexOf(_selected!),
                  onClose: () => setState(() => _selected = null),
                  onFilter: (String f) => setState(() => _txFilter = f),
                  onOpen: () => _openRegister(_selected!),
                  onCloseSession: () => _closeRegister(_selected!),
                  onStats: () => _showStats(_selected!),
                  onExportPdf: () => _exportPdf(),
                  onTransfer: () => _openTransferSheet(from: _selected),
                  onCotiser: () => _cotiserEpargne(_selected!),
                  onRetrait: () => _retraitEpargne(_selected!),
                  onEdit: _openEditSheet,
                  onArchive: () => _archiveRegister(_selected!),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  // ── Toolbar (libellé + actions globales) ──────────────────────────────────
  Widget _buildToolbar() {
    final bool canTransfer = _openCount >= 2;
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Gestion des caisses — coffre-fort central et caisses secondaires.',
            style: TextStyle(fontSize: 12, color: _kSlate600),
          ),
          const SizedBox(height: 12),
          GradientButton(
            label: 'Nouvelle caisse',
            icon: Icons.add,
            onPressed: _openCreateSheet,
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: canTransfer && !_busy ? _openTransferSheet : null,
                  icon: const Icon(Icons.swap_horiz, size: 16),
                  label: const Text('Transférer'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _kIndigo600,
                    side: BorderSide(
                        color: _kIndigo600.withValues(alpha: 0.4)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _registers.isEmpty || _busy
                      ? null
                      : () => _exportPdf(all: true),
                  icon: const Icon(Icons.picture_as_pdf, size: 16),
                  label: const Text('PDF global'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _kRose700,
                    side: BorderSide(color: _kRose300),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _registers.isEmpty || _busy ? null : _exportExcel,
                  icon: const Icon(Icons.grid_on_outlined, size: 16),
                  label: const Text('Exporter Excel'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _kEmerald700,
                    side: BorderSide(color: _kEmerald600.withValues(alpha: 0.4)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _registers.isEmpty || _busy
                      ? null
                      : _exportRegistersPdf,
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                  label: const Text('Exporter PDF'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFB91C1C),
                    side: const BorderSide(color: Color(0xFFFECACA)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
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

  // ── Bandeau statistiques globales (4 cartes web) ──────────────────────────
  Widget _buildGlobalStats() {
    return Column(
      children: <Widget>[
        // Solde total — carte dégradée sombre (web : slate-900 → indigo-900).
        FadeSlideIn(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[_kSlate900, _kIndigo900],
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('SOLDE TOTAL',
                    style: TextStyle(
                        fontSize: 10,
                        color: _kSlate400,
                        letterSpacing: 1.2,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(_money(_totalBalance),
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: Colors.white)),
                const Text('FCFA',
                    style: TextStyle(fontSize: 11, color: _kSlate400)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: _StatTile(
                label: 'CAISSES OUVERTES',
                value: '$_openCount',
                suffix: '/${_registers.length}',
                valueColor: _kEmerald600,
                extra: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: <Widget>[
                    for (final FinanceCashRegistersRegister r
                        in _registers.take(12))
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: r.isOpen ? _kEmerald500Bar : _kSlate200,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _StatTile(
                label: 'TRANSACTIONS TOTALES',
                value: _nf.format(_totalTransactions),
                valueColor: _kIndigo600,
                sub: 'toutes caisses',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _StatTile(
          label: 'CAISSES ACTIVES',
          value: '$_activeCount',
          valueColor: _kBlue600,
          sub: 'caisses configurées',
        ),
      ],
    );
  }

  // ── Onglets internes (chips horizontales) ─────────────────────────────────
  Widget _buildTabs() {
    final List<({String id, String label, IconData icon})> tabs =
        <({String id, String label, IconData icon})>[
      (id: 'dashboard', label: 'Tableau de bord', icon: Icons.bar_chart),
      (id: 'caisses', label: 'Caisses', icon: Icons.account_balance_wallet),
      (id: 'historique',
          label: 'Historique des transferts',
          icon: Icons.schedule),
    ];
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: tabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext c, int i) {
          final ({String id, String label, IconData icon}) tab = tabs[i];
          final bool active = tab.id == _activeTab;
          return Material(
            color: active ? _kIndigo600 : Colors.white,
            borderRadius: BorderRadius.circular(19),
            child: InkWell(
              onTap: () {
                setState(() => _activeTab = tab.id);
                if (tab.id == 'historique') _loadTransfers();
                if (tab.id == 'dashboard') _loadDashboard();
              },
              borderRadius: BorderRadius.circular(19),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(19),
                  border: Border.all(
                    color: active ? _kIndigo600 : _kSlate200,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(tab.icon,
                        size: 14,
                        color: active ? Colors.white : _kSlate500),
                    const SizedBox(width: 6),
                    Text(
                      tab.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                        color: active ? Colors.white : _kSlate700,
                      ),
                    ),
                    if (tab.id == 'historique' && _transfers.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: active ? Colors.white : _kIndigo100,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          '${_transfers.length}',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: active ? _kIndigo600 : _kIndigo700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ── Onglet « Caisses » : coffre-fort + caisses secondaires ────────────────
  List<Widget> _buildCaissesTab() {
    final FinanceCashRegistersRegister? main = _mainRegister;
    final List<FinanceCashRegistersRegister> secondary = _secondaryRegisters;
    return <Widget>[
      if (main != null)
        FadeSlideIn(
          child: _MainVaultCard(
            register: main,
            onTap: () => _select(main, fetchDetails: false),
          ),
        ),
      if (secondary.isNotEmpty) ...<Widget>[
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 0.82,
          ),
          itemCount: secondary.length,
          itemBuilder: (BuildContext c, int i) {
            return FadeSlideIn(
              delay: Duration(milliseconds: 30 * (i > 6 ? 6 : i)),
              child: _SecondaryRegisterCard(
                register: secondary[i],
                color: _caisseColors[i % _caisseColors.length],
                onTap: () => _select(secondary[i]),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: const <Widget>[
            _LegendItem(color: _kEmerald400, label: 'Ouverte'),
            _LegendItem(color: _kSlate300, label: 'Fermée'),
            _LegendItem(icon: Icons.inventory_2, color: _kSlate300, label: 'Archivée'),
          ],
        ),
      ],
    ];
  }

  // ── Onglet « Historique des transferts » ──────────────────────────────────
  Widget _buildHistoriqueTab() {
    return HelmCard(
      padding: EdgeInsets.zero,
      child: _transfersLoading
          ? const Padding(
              padding: EdgeInsets.all(40),
              child: Center(
                child: SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                ),
              ),
            )
          : _transfers.isEmpty
              ? const Padding(
                  padding:
                      EdgeInsets.symmetric(vertical: 44, horizontal: 16),
                  child: Column(
                    children: <Widget>[
                      Icon(Icons.schedule, size: 40, color: _kSlate300),
                      SizedBox(height: 10),
                      Text(
                        'Aucun transfert enregistré pour le moment.',
                        style: TextStyle(fontSize: 12.5, color: _kSlate500),
                        textAlign: TextAlign.center,
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Les transferts entre caisses apparaîtront ici automatiquement.',
                        style: TextStyle(fontSize: 11, color: _kSlate400),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                )
              : Column(
                  children: <Widget>[
                    for (int i = 0; i < _transfers.length; i++)
                      _TransferRow(
                        transfer: _transfers[i],
                        last: i == _transfers.length - 1,
                      ),
                  ],
                ),
    );
  }

  // ── Onglet « Tableau de bord » ────────────────────────────────────────────
  Widget _buildDashboardTab() {
    if (_dashboardLoading && _dashboard.isEmpty) {
      return const ShimmerBox(width: double.infinity, height: 280, radius: 16);
    }
    if (_dashboard.isEmpty) {
      return HelmCard(
        padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 16),
        child: Column(
          children: const <Widget>[
            Icon(Icons.bar_chart, size: 40, color: _kSlate300),
            SizedBox(height: 10),
            Text(
              'Aucune donnée disponible pour le tableau de bord.',
              style: TextStyle(fontSize: 12.5, color: _kSlate500),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    final double totalEncaisse = _m(_dashboard['totalEncaisse']);
    final double totalDepense = _m(_dashboard['totalDepense']);
    final double soldeNet = _m(_dashboard['totalSoldeNet']);
    final double soldeCourant = _m(_dashboard['totalSoldeCourant']);
    final List<Map<String, dynamic>> byRegister = _list(_dashboard['byRegister'])
        .whereType<Map<String, dynamic>>()
        .toList();
    final List<Map<String, dynamic>> monthly =
        _list(_dashboard['monthlyEvolution']).whereType<Map<String, dynamic>>().toList();
    final List<Map<String, dynamic>> negatives = byRegister
        .where((Map<String, dynamic> r) => _m(r['currentBalance']) < 0)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _DashboardKpi(
                label: 'Total encaissé',
                value: _money(totalEncaisse),
                icon: Icons.trending_up,
                color: _kEmerald600,
                bg: _kEmerald50,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _DashboardKpi(
                label: 'Total dépensé',
                value: _money(totalDepense),
                icon: Icons.trending_down,
                color: _kRose600,
                bg: _kRose50,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: _DashboardKpi(
                label: 'Solde net',
                value: _money(soldeNet),
                icon: Icons.account_balance_wallet,
                color: soldeNet >= 0 ? _kIndigo600 : _kRose700,
                bg: soldeNet >= 0 ? _kIndigo50 : _kRose50,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _DashboardKpi(
                label: 'Solde courant',
                value: _money(soldeCourant),
                icon: Icons.account_balance_wallet,
                color: soldeCourant >= 0 ? _kAmber700 : _kRose700,
                bg: soldeCourant >= 0 ? _kAmber50 : _kRose50,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (byRegister.isNotEmpty) ...<Widget>[
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Entrées / Sorties par caisse',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _kSlate700)),
                const SizedBox(height: 14),
                _GroupedBars(
                  data: <({String label, double a, double b})>[
                    for (final Map<String, dynamic> r in byRegister)
                      (
                        label: _s(r['code'], '?'),
                        a: _m(r['totalEncaisse']),
                        b: _m(r['totalDepense']),
                      ),
                  ],
                  colorA: _kEmerald500Bar,
                  colorB: _kRose500Bar,
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const <Widget>[
                    _LegendItem(color: _kEmerald500Bar, label: 'Encaissements'),
                    SizedBox(width: 16),
                    _LegendItem(color: _kRose500Bar, label: 'Dépenses'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Répartition du solde par caisse',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _kSlate700)),
                const SizedBox(height: 12),
                ..._proportionBars(
                  byRegister
                      .where((Map<String, dynamic> r) =>
                          _m(r['currentBalance']) > 0)
                      .toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (monthly.isNotEmpty) ...<Widget>[
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Évolution mensuelle (Encaissements vs Dépenses)',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _kSlate700)),
                const SizedBox(height: 14),
                _GroupedBars(
                  data: <({String label, double a, double b})>[
                    for (final Map<String, dynamic> e in monthly)
                      (
                        label: _s(e['monthLabel'], '?'),
                        a: _m(e['encaisse']),
                        b: _m(e['depense']),
                      ),
                  ],
                  colorA: _kEmerald500Bar,
                  colorB: _kRose500Bar,
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const <Widget>[
                    _LegendItem(color: _kEmerald500Bar, label: 'Encaissements'),
                    SizedBox(width: 16),
                    _LegendItem(color: _kRose500Bar, label: 'Dépenses'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (negatives.isNotEmpty) ...<Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _kRose50,
              border: Border.all(color: _kRose200),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(Icons.warning_amber_rounded,
                        size: 18, color: _kRose600),
                    SizedBox(width: 8),
                    Text('Caisses en solde négatif',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: _kRose700)),
                  ],
                ),
                const SizedBox(height: 10),
                for (final Map<String, dynamic> r in negatives)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: _kRose200),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('${_s(r['name'])} (${_s(r['code'])})',
                            style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: _kRose700)),
                        const SizedBox(height: 2),
                        Text(
                          'Solde : ${_money(_m(r['currentBalance']))} · Encaissé : ${_money(_m(r['totalEncaisse']))} · Dépensé : ${_money(_m(r['totalDepense']))}',
                          style: const TextStyle(
                              fontSize: 11, color: _kSlate500),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 32,
                          child: OutlinedButton.icon(
                            onPressed: () {
                              final FinanceCashRegistersRegister? match =
                                  _findById(_s(r['id']));
                              if (match != null) _alertPromoter(match);
                            },
                            icon: const Icon(Icons.notifications_active,
                                size: 14),
                            label: const Text('Alerter le promoteur'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _kRose700,
                              side: BorderSide(color: _kRose300),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                              textStyle: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (byRegister.isNotEmpty)
          HelmCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: _kSlate200)),
                  ),
                  child: const Text('Récapitulatif par caisse',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _kSlate700)),
                ),
                for (final Map<String, dynamic> r in byRegister)
                  _RecapRow(
                    row: r,
                    last: r == byRegister.last,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  // Barres proportionnelles du camembert web (sans package de graphiques).
  List<Widget> _proportionBars(List<Map<String, dynamic>> data) {
    final double total = data.fold<double>(
        0, (double s, Map<String, dynamic> r) => s + _m(r['currentBalance']));
    if (total <= 0) {
      return <Widget>[
        const Text('Aucune caisse avec solde positif.',
            style: TextStyle(fontSize: 11.5, color: _kSlate400)),
      ];
    }
    return <Widget>[
      for (int i = 0; i < data.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '${_s(data[i]['code'], '?')} · ${_money(_m(data[i]['currentBalance']))}',
                      style: const TextStyle(
                          fontSize: 11, color: _kSlate600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '${(_m(data[i]['currentBalance']) / total * 100).toStringAsFixed(0)}%',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: _pieColors[i % _pieColors.length],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: Container(
                  height: 8,
                  color: _kSlate200,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(
                      begin: 0,
                      end: (_m(data[i]['currentBalance']) / total).clamp(0.0, 1.0),
                    ),
                    duration: HelmMotion.slow,
                    curve: HelmMotion.ease,
                    builder: (BuildContext c, double t, _) =>
                        FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: t,
                      child: Container(
                        decoration: BoxDecoration(
                          color: _pieColors[i % _pieColors.length],
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Petits widgets de présentation
// ═══════════════════════════════════════════════════════════════════════════
class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.valueColor,
    this.suffix,
    this.sub,
    this.extra,
  });

  final String label;
  final String value;
  final Color valueColor;
  final String? suffix;
  final String? sub;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label,
              style: const TextStyle(
                  fontSize: 9.5,
                  color: _kSlate500,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(value,
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: valueColor)),
              if (suffix != null)
                Text(suffix!,
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: _kSlate400)),
            ],
          ),
          if (extra != null) ...<Widget>[const SizedBox(height: 6), extra!],
          if (sub != null)
            Text(sub!,
                style:
                    const TextStyle(fontSize: 10.5, color: _kSlate400)),
        ],
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.color, required this.label, this.icon});

  final Color color;
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (icon != null)
          Icon(icon, size: 12, color: color)
        else
          Container(
            width: 8,
            height: 8,
            decoration:
                BoxDecoration(shape: BoxShape.circle, color: color),
          ),
        const SizedBox(width: 4),
        Text(label,
            style: const TextStyle(fontSize: 10.5, color: _kSlate500)),
      ],
    );
  }
}

class _DashboardKpi extends StatelessWidget {
  const _DashboardKpi({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.bg,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(height: 8),
          Text(label.toUpperCase(),
              style: const TextStyle(
                  fontSize: 9,
                  color: _kSlate500,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8)),
          const SizedBox(height: 2),
          Text(value,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: color)),
        ],
      ),
    );
  }
}

/// Barres groupées animées (sans package) — remplace les BarChart recharts.
class _GroupedBars extends StatelessWidget {
  const _GroupedBars({
    required this.data,
    required this.colorA,
    required this.colorB,
  });

  final List<({String label, double a, double b})> data;
  final Color colorA;
  final Color colorB;

  @override
  Widget build(BuildContext context) {
    double max = 1;
    for (final ({String label, double a, double b}) d in data) {
      if (d.a > max) max = d.a;
      if (d.b > max) max = d.b;
    }
    final List<({String label, double a, double b})> shown =
        data.length > 8 ? data.sublist(0, 8) : data;
    return SizedBox(
      height: 150,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final ({String label, double a, double b}) d in shown)
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      _Bar(fraction: d.a / max, color: colorA),
                      const SizedBox(width: 3),
                      _Bar(fraction: d.b / max, color: colorB),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    d.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 8.5, color: _kSlate500),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.fraction, required this.color});

  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final double f = fraction.clamp(0.0, 1.0);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: f),
      duration: HelmMotion.slow,
      curve: HelmMotion.ease,
      builder: (BuildContext c, double t, _) => Container(
        width: 10,
        height: 96 * t,
        decoration: BoxDecoration(
          color: color,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
        ),
      ),
    );
  }
}

class _RecapRow extends StatelessWidget {
  const _RecapRow({required this.row, required this.last});

  final Map<String, dynamic> row;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final double soldeNet = _m(row['soldeNet']);
    final double currentBalance = _m(row['currentBalance']);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last
            ? null
            : const Border(bottom: BorderSide(color: _kSlate200)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: _kIndigo50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _s(row['code'], '?'),
                  style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      fontFamily: 'monospace',
                      color: _kIndigo700),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(_s(row['name']),
                    style: const TextStyle(
                        fontSize: 12, color: _kSlate700),
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: Text('Encaissé\n${_money(_m(row['totalEncaisse']))}',
                    style: const TextStyle(
                        fontSize: 10.5, color: _kEmerald700, height: 1.4)),
              ),
              Expanded(
                child: Text('Dépensé\n${_money(_m(row['totalDepense']))}',
                    style: const TextStyle(
                        fontSize: 10.5, color: _kRose700, height: 1.4)),
              ),
              Expanded(
                child: Text(
                    'Solde net\n${_money(soldeNet)}',
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: soldeNet >= 0 ? _kIndigo700 : _kRose700,
                        height: 1.4)),
              ),
              Expanded(
                child: Text('Courant\n${_money(currentBalance)}',
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color:
                            currentBalance >= 0 ? _kSlate700 : _kRose700,
                        height: 1.4)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${_i(row['nbTransactions'])} tx / ${_i(row['nbDepenses'])} dép.',
            style: const TextStyle(fontSize: 10, color: _kSlate400),
          ),
        ],
      ),
    );
  }
}

class _TransferRow extends StatelessWidget {
  const _TransferRow({required this.transfer, required this.last});

  final FinanceCashRegistersTransfer transfer;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: transfer.isAuto ? _kViolet50.withValues(alpha: 0.5) : null,
        border: last
            ? null
            : const Border(bottom: BorderSide(color: _kSlate200)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  transfer.createdAt == null
                      ? '—'
                      : _fmtDateTime(transfer.createdAt!),
                  style: const TextStyle(
                      fontSize: 11, color: _kSlate600),
                ),
              ),
              if (transfer.isAuto)
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: _kViolet100,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: const Text('AUTO',
                      style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: _kViolet700)),
                ),
              const SizedBox(width: 8),
              Text(
                _money(transfer.amount),
                style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w900,
                    color: _kIndigo600),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              _CodeChip(code: transfer.fromCode, color: _kRose50, textColor: _kRose700),
              const SizedBox(width: 6),
              Expanded(
                child: Text(transfer.fromName,
                    style: const TextStyle(fontSize: 11, color: _kSlate600),
                    overflow: TextOverflow.ellipsis),
              ),
              const Icon(Icons.arrow_forward, size: 12, color: _kSlate400),
              const SizedBox(width: 6),
              _CodeChip(code: transfer.toCode, color: _kEmerald50, textColor: _kEmerald700),
              const SizedBox(width: 6),
              Expanded(
                child: Text(transfer.toName,
                    style: const TextStyle(fontSize: 11, color: _kSlate600),
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          if (transfer.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(transfer.note,
                  style: const TextStyle(
                      fontSize: 10.5, color: _kSlate500),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
          if (transfer.reference.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(transfer.reference,
                  style: const TextStyle(
                      fontSize: 9, fontFamily: 'monospace', color: _kSlate400)),
            ),
        ],
      ),
    );
  }
}

class _CodeChip extends StatelessWidget {
  const _CodeChip({
    required this.code,
    required this.color,
    required this.textColor,
  });

  final String code;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        code.isEmpty ? '—' : code,
        style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            fontFamily: 'monospace',
            color: textColor),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte coffre-fort central (web : carte sombre 264px + halos pulsants)
// ═══════════════════════════════════════════════════════════════════════════
class _MainVaultCard extends StatelessWidget {
  const _MainVaultCard({required this.register, required this.onTap});

  final FinanceCashRegistersRegister register;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: register.isOpen
                ? const <Color>[_kSlate900, _kIndigo900, _kSlate900]
                : const <Color>[Color(0xFF334155), _kSlate900],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: register.isOpen
                ? _kEmerald400.withValues(alpha: 0.5)
                : _kSlate500.withValues(alpha: 0.3),
            width: 2,
          ),
          boxShadow: HelmPalette.cardShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.diamond_outlined,
                      size: 22, color: Colors.white),
                ),
                const Spacer(),
                if (register.isOpen)
                  const Row(
                    children: <Widget>[
                      Icon(Icons.circle, size: 8, color: _kEmerald400),
                      SizedBox(width: 6),
                      Text('Ouverte',
                          style: TextStyle(
                              fontSize: 11,
                              color: _kEmerald400,
                              fontWeight: FontWeight.w700)),
                    ],
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: _kSlate600.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: const Row(
                      children: <Widget>[
                        Icon(Icons.lock, size: 10, color: _kSlate300),
                        SizedBox(width: 4),
                        Text('Fermée',
                            style: TextStyle(
                                fontSize: 11, color: _kSlate300)),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(register.code.toUpperCase(),
                style: const TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.5,
                    color: _kSlate400,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(register.name,
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.white)),
            if (register.description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 4),
                child: Text(
                  register.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10, color: _kSlate300),
                ),
              ),
            const SizedBox(height: 6),
            Text(
              _money(register.currentBalance),
              style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  color: Colors.white),
            ),
            const SizedBox(height: 4),
            Text(
              'FCFA · ${register.txCount} transactions',
              style: const TextStyle(fontSize: 11, color: _kSlate400),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte caisse secondaire (grille 2 colonnes — adaptée de la constellation
// circulaire web, même contenu : icône couleur, code, nom, badge promoteur,
// solde, transactions, verrou/archivage)
// ═══════════════════════════════════════════════════════════════════════════
class _SecondaryRegisterCard extends StatelessWidget {
  const _SecondaryRegisterCard({
    required this.register,
    required this.color,
    required this.onTap,
  });

  final FinanceCashRegistersRegister register;
  final _CaisseColor color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      onTap: onTap,
      padding: const EdgeInsets.all(12),
      borderColor: register.isOpen ? color.start.withValues(alpha: 0.5) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: <Color>[color.start, color.end],
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(_caisseIcon(register),
                    size: 16, color: Colors.white),
              ),
              const Spacer(),
              if (register.isOpen)
                const Icon(Icons.circle, size: 8, color: _kEmerald400)
              else
                const Icon(Icons.lock, size: 11, color: _kSlate300),
            ],
          ),
          const SizedBox(height: 8),
          Text(register.code.toUpperCase(),
              style: const TextStyle(
                  fontSize: 9,
                  fontFamily: 'monospace',
                  letterSpacing: 0.5,
                  color: _kSlate400,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(register.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: _kSlate800)),
          if (register.code.toUpperCase() == 'FONDE')
            Container(
              margin: const EdgeInsets.only(top: 3),
              padding:
                  const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: _kAmber100,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: _kAmber200),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.workspace_premium, size: 9, color: _kAmber700),
                  SizedBox(width: 2),
                  Text('Promoteur',
                      style: TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w800,
                          color: _kAmber700)),
                ],
              ),
            ),
          const Spacer(),
          Text(
            _money(register.currentBalance),
            style:
                TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: color.text),
          ),
          Text('${register.txCount} transactions',
              style: const TextStyle(fontSize: 9.5, color: _kSlate400)),
          if (!register.isActive)
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(Icons.inventory_2, size: 11, color: _kSlate300),
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Panneau de détails d'une caisse (web : panneau inline au clic)
// ═══════════════════════════════════════════════════════════════════════════
class _RegisterDetail extends StatelessWidget {
  const _RegisterDetail({
    required this.register,
    required this.transfers,
    required this.txFilter,
    required this.busy,
    required this.mainRegister,
    required this.secondaryIndex,
    required this.onClose,
    required this.onFilter,
    required this.onOpen,
    required this.onCloseSession,
    required this.onStats,
    required this.onExportPdf,
    required this.onTransfer,
    required this.onCotiser,
    required this.onRetrait,
    required this.onEdit,
    required this.onArchive,
  });

  final FinanceCashRegistersRegister register;
  final List<FinanceCashRegistersTransfer> transfers;
  final String txFilter;
  final bool busy;
  final FinanceCashRegistersRegister? mainRegister;
  final int secondaryIndex;
  final VoidCallback onClose;
  final ValueChanged<String> onFilter;
  final VoidCallback onOpen;
  final VoidCallback onCloseSession;
  final VoidCallback onStats;
  final VoidCallback onExportPdf;
  final VoidCallback onTransfer;
  final VoidCallback onCotiser;
  final VoidCallback onRetrait;
  final VoidCallback onEdit;
  final VoidCallback onArchive;

  bool get _isMain =>
      register.code.toUpperCase() == 'MAIN' ||
      (mainRegister != null && mainRegister!.id == register.id);

  _CaisseColor get _color =>
      _caisseColors[secondaryIndex % _caisseColors.length];

  @override
  Widget build(BuildContext context) {
    final Color headerStart =
        _isMain ? _kSlate900 : _color.start;
    final Color headerEnd = _isMain ? _kIndigo900 : _color.end;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _kSlate200),
        boxShadow: HelmPalette.cardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // ── En-tête coloré (dégradé de la caisse, comme le web) ──
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: <Color>[headerStart, headerEnd]),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(_caisseIcon(register),
                      size: 22, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(register.code.toUpperCase(),
                          style: TextStyle(
                              fontSize: 10,
                              letterSpacing: 1,
                              color: Colors.white.withValues(alpha: 0.7),
                              fontWeight: FontWeight.w700)),
                      Text(register.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Colors.white)),
                      Text(register.location.isEmpty ? '—' : register.location,
                          style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withValues(alpha: 0.7))),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    _statusBadge(),
                    IconButton(
                      onPressed: onClose,
                      icon: Icon(Icons.close,
                          size: 18, color: Colors.white.withValues(alpha: 0.7)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // ── KPIs ──
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _DetailKpi(
                          label: 'Solde courant',
                          value: _money(register.currentBalance)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _DetailKpi(
                          label: "Solde d'ouverture",
                          value: _money(register.openingBalance)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _DetailKpi(
                          label: 'Encaissements',
                          value: '${register.txCount}',
                          valueColor: _kIndigo600),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _DetailKpi(
                          label: 'Transferts reçus',
                          value: '${register.incomingTransfers.length}',
                          valueColor: _kEmerald700,
                          bg: _kEmerald50,
                          border: _kEmerald100),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _DetailKpi(
                    label: 'Transferts émis',
                    value: '${register.outgoingTransfers.length}',
                    valueColor: _kRose700,
                    bg: _kRose50,
                    border: _kRose100),

                // ── Stats Tontine / Épargne ──
                if (register.code.toUpperCase() == 'TONTINE')
                  _TontineStats(
                    register: register,
                    transfers: transfers,
                  ),

                const SizedBox(height: 14),
                _infoRows(),
                if (register.description.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  const Text('Description',
                      style: TextStyle(
                          fontSize: 11,
                          color: _kSlate500,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(register.description,
                      style: const TextStyle(
                          fontSize: 12, color: _kSlate700)),
                ],
                if (register.bankName.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 14),
                  _bankBlock(),
                ],

                // ── Filtre type de mouvement ──
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    const Text('Filtrer :',
                        style: TextStyle(
                            fontSize: 11.5,
                            color: _kSlate500,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: <Widget>[
                            _FilterChip(
                              label: 'Tous',
                              active: txFilter == 'all',
                              activeColor: _kIndigo600,
                              onTap: () => onFilter('all'),
                            ),
                            const SizedBox(width: 6),
                            _FilterChip(
                              label: 'Encaissements',
                              active: txFilter == 'encaissements',
                              activeColor: _kEmerald600,
                              onTap: () => onFilter('encaissements'),
                            ),
                            const SizedBox(width: 6),
                            _FilterChip(
                              label: 'Dépenses',
                              active: txFilter == 'depenses',
                              activeColor: _kRose600,
                              onTap: () => onFilter('depenses'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),

                // ── Transactions récentes ──
                if (txFilter != 'depenses' &&
                    register.transactions.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 14),
                  _txSectionHeader(
                    'Transactions récentes (encaissements)',
                    '${register.txCount > 0 ? register.txCount : register.transactions.length} au total',
                  ),
                  const SizedBox(height: 6),
                  for (final FinanceCashRegistersTx tx in register.transactions)
                    _TxTile(tx: tx, registerCode: register.code),
                ],

                // ── Dépenses approuvées ──
                if (txFilter != 'encaissements' &&
                    register.expenseDebits.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 14),
                  _txSectionHeader(
                    'Dépenses approuvées (sorties)',
                    '${register.expenseDebits.length} dépense(s) · ${_money(register.expenseDebits.fold<double>(0, (double s, FinanceCashRegistersExpenseDebit e) => s + e.amount))}',
                    rose: true,
                  ),
                  const SizedBox(height: 6),
                  for (final FinanceCashRegistersExpenseDebit e
                      in register.expenseDebits)
                    _ExpenseDebitTile(debit: e),
                ],

                // ── Transferts reçus ──
                if (register.incomingTransfers.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 14),
                  _txSectionHeader(
                    "Transferts reçus d'autres caisses (allocations automatiques + manuels)",
                    '${register.incomingTransfers.length} transfert(s)',
                  ),
                  const SizedBox(height: 6),
                  for (final FinanceCashRegistersTransfer t
                      in register.incomingTransfers)
                    _IncomingTransferTile(t: t),
                ],

                // ── Transferts émis ──
                if (register.outgoingTransfers.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 14),
                  _txSectionHeader(
                    "Transferts émis vers d'autres caisses (allocations automatiques + manuels)",
                    '${register.outgoingTransfers.length} transfert(s)',
                    rose: true,
                  ),
                  const SizedBox(height: 6),
                  for (final FinanceCashRegistersTransfer t
                      in register.outgoingTransfers)
                    _OutgoingTransferTile(t: t),
                ],

                // ── Actions ──
                const SizedBox(height: 16),
                Divider(color: _kSlate200, height: 1),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    if (register.isActive && !register.isOpen)
                      _ActionButton(
                        label: 'Ouvrir la caisse',
                        icon: Icons.lock_open,
                        bg: _kEmerald600,
                        fg: Colors.white,
                        busy: busy,
                        onPressed: onOpen,
                      ),
                    if (register.isOpen)
                      _ActionButton(
                        label: 'Fermer la caisse',
                        icon: Icons.lock,
                        bg: _kRose600,
                        fg: Colors.white,
                        busy: busy,
                        onPressed: onCloseSession,
                      ),
                    _ActionButton(
                      label: 'Statistiques',
                      icon: Icons.bar_chart,
                      border: _kSlate300,
                      fg: _kSlate700,
                      onPressed: onStats,
                    ),
                    _ActionButton(
                      label: 'PDF',
                      icon: Icons.picture_as_pdf,
                      border: _kRose300,
                      fg: _kRose700,
                      onPressed: onExportPdf,
                    ),
                    if (register.isOpen)
                      _ActionButton(
                        label: 'Transférer',
                        icon: Icons.swap_horiz,
                        border: _kIndigo100,
                        fg: _kIndigo600,
                        onPressed: onTransfer,
                      ),
                    if (register.code.toUpperCase() == 'TONTINE')
                      _ActionButton(
                        label: "Retirer de l'épargne",
                        icon: Icons.arrow_circle_down,
                        border: _kRose200,
                        fg: _kRose600,
                        onPressed: onRetrait,
                      )
                    else if (register.code.toUpperCase() != 'ONLINE' &&
                        register.isOpen)
                      _ActionButton(
                        label: "Cotiser vers l'épargne",
                        icon: Icons.savings,
                        border: _kEmerald100,
                        fg: _kEmerald600,
                        busy: busy,
                        onPressed: onCotiser,
                      ),
                    _ActionButton(
                      label: 'Modifier',
                      icon: Icons.edit_outlined,
                      border: _kSlate300,
                      fg: _kSlate700,
                      onPressed: onEdit,
                    ),
                    if (register.isActive)
                      _ActionButton(
                        label: 'Archiver',
                        icon: Icons.inventory_2,
                        border: _kRose200,
                        fg: _kRose600,
                        onPressed: onArchive,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBadge() {
    if (register.isOpen) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: _kEmerald500Bar.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: _kEmerald500Bar.withValues(alpha: 0.3)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.circle, size: 7, color: _kEmerald400),
            SizedBox(width: 5),
            Text('Ouverte',
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: _kEmerald400)),
          ],
        ),
      );
    }
    if (register.isActive) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.20),
          borderRadius: BorderRadius.circular(99),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.lock, size: 10, color: Colors.white70),
            SizedBox(width: 4),
            Text('Fermée',
                style: TextStyle(fontSize: 10, color: Colors.white70)),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.20),
        borderRadius: BorderRadius.circular(99),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.inventory_2, size: 10, color: Colors.white38),
          SizedBox(width: 4),
          Text('Archivée',
              style: TextStyle(fontSize: 10, color: Colors.white38)),
        ],
      ),
    );
  }

  Widget _infoRows() {
    final String responsible = register.responsibleUser == null
        ? 'Non assigné'
        : register.responsibleUser!.fullName;
    final String openedBy =
        register.openedBy == null ? '—' : register.openedBy!.fullName;
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _InfoField(
                  label: 'Responsable', value: responsible),
            ),
            Expanded(
              child: _InfoField(
                  label: 'Dernière ouverture',
                  value: register.openedAt == null
                      ? '—'
                      : _fmtDateTime(register.openedAt!)),
            ),
          ],
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: _InfoField(
                  label: 'Ouverte par', value: openedBy),
            ),
            Expanded(
              child: _InfoField(
                  label: 'Dernière fermeture',
                  value: register.closedAt == null
                      ? '—'
                      : _fmtDateTime(register.closedAt!)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _bankBlock() {
    final String accountType = register.bankAccountType == 'COURANT'
        ? 'Compte courant'
        : (register.bankAccountType == 'EPARGNE'
            ? 'Compte épargne'
            : register.bankAccountType);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kAmber50,
        border: Border.all(color: _kAmber200),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Row(
            children: <Widget>[
              Icon(Icons.account_balance, size: 14, color: _kAmber600),
              SizedBox(width: 6),
              Text('Informations bancaires',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: _kAmber800)),
            ],
          ),
          const SizedBox(height: 8),
          _bankLine('Banque :', register.bankName),
          if (register.bankAccountNumber.isNotEmpty)
            _bankLine('N° compte :', register.bankAccountNumber),
          if (register.bankIBAN.isNotEmpty)
            _bankLine('IBAN :', register.bankIBAN),
          if (register.bankBranch.isNotEmpty)
            _bankLine('Agence :', register.bankBranch),
          if (accountType.isNotEmpty)
            _bankLine('Type :', accountType),
          if (register.bankContact.isNotEmpty)
            _bankLine('Contact :', register.bankContact),
        ],
      ),
    );
  }

  Widget _bankLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: RichText(
        text: TextSpan(
          style: const TextStyle(fontSize: 11.5),
          children: <InlineSpan>[
            TextSpan(text: '$label ',
                style: const TextStyle(color: _kSlate500)),
            TextSpan(text: value,
                style: const TextStyle(
                    color: _kSlate800, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  Widget _txSectionHeader(String title, String badge, {bool rose = false}) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
                fontSize: 11,
                color: _kSlate500,
                fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: rose ? _kRose50 : Colors.white,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: rose ? _kRose200 : _kSlate300),
          ),
          child: Text(
            badge,
            style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: rose ? _kRose700 : _kSlate500),
          ),
        ),
      ],
    );
  }
}

class _DetailKpi extends StatelessWidget {
  const _DetailKpi({
    required this.label,
    required this.value,
    this.valueColor,
    this.bg,
    this.border,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final Color? bg;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg ?? _kSlate100.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border ?? _kSlate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label,
              style: const TextStyle(
                  fontSize: 10.5, color: _kSlate500)),
          const SizedBox(height: 2),
          Text(value,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: valueColor ?? _kSlate900)),
        ],
      ),
    );
  }
}

class _InfoField extends StatelessWidget {
  const _InfoField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, right: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label,
              style: const TextStyle(
                  fontSize: 10.5, color: _kSlate500)),
          const SizedBox(height: 1),
          Text(value,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _kSlate800)),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.active,
    required this.activeColor,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? activeColor : _kSlate100,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : _kSlate600,
          ),
        ),
      ),
    );
  }
}

class _TontineStats extends StatelessWidget {
  const _TontineStats({required this.register, required this.transfers});

  final FinanceCashRegistersRegister register;
  final List<FinanceCashRegistersTransfer> transfers;

  @override
  Widget build(BuildContext context) {
    final List<FinanceCashRegistersTransfer> related = transfers
        .where((FinanceCashRegistersTransfer t) =>
            t.fromCashRegisterId == register.id ||
            t.toCashRegisterId == register.id)
        .toList();
    final double cotisations = related
        .where((FinanceCashRegistersTransfer t) =>
            t.toCashRegisterId == register.id)
        .fold<double>(0, (double s, FinanceCashRegistersTransfer t) => s + t.amount);
    final double retraits = related
        .where((FinanceCashRegistersTransfer t) =>
            t.fromCashRegisterId == register.id)
        .fold<double>(0, (double s, FinanceCashRegistersTransfer t) => s + t.amount);
    final int nbCotisations = related
        .where((FinanceCashRegistersTransfer t) =>
            t.toCashRegisterId == register.id)
        .length;
    final int nbRetraits = related
        .where((FinanceCashRegistersTransfer t) =>
            t.fromCashRegisterId == register.id)
        .length;
    final int days = register.createdAt == null
        ? 1
        : (DateTime.now().difference(register.createdAt!).inDays).clamp(1, 1 << 30);
    final double croissance = cotisations / days;

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[_kEmerald50, _kTeal50],
        ),
        border: Border.all(color: _kTeal200),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Row(
            children: <Widget>[
              Icon(Icons.savings, size: 15, color: _kEmerald600),
              SizedBox(width: 6),
              Text('Épargne Tontine — Suivi',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF065F46))),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _TontineTile(
                  label: 'Total cotisations',
                  value: _money(cotisations),
                  sub: '$nbCotisations cotisation(s)',
                  valueColor: _kEmerald700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _TontineTile(
                  label: 'Total retraits',
                  value: _money(retraits),
                  sub: '$nbRetraits retrait(s)',
                  valueColor: _kRose700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _TontineTile(
                  label: 'Épargne nette',
                  value: _money(cotisations - retraits),
                  sub: 'Cotisations − Retraits',
                  valueColor: _kSlate800,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _TontineTile(
                  label: 'Croissance / jour',
                  value: _money(croissance),
                  sub: '$days jour(s) depuis création',
                  valueColor: _kBlue700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TontineTile extends StatelessWidget {
  const _TontineTile({
    required this.label,
    required this.value,
    required this.sub,
    required this.valueColor,
  });

  final String label;
  final String value;
  final String sub;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kSlate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label.toUpperCase(),
              style: const TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6)),
          const SizedBox(height: 2),
          Text(value,
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w900,
                  color: valueColor)),
          Text(sub,
              style: const TextStyle(fontSize: 9, color: _kSlate400)),
        ],
      ),
    );
  }
}

class _TxTile extends StatelessWidget {
  const _TxTile({required this.tx, required this.registerCode});

  final FinanceCashRegistersTx tx;
  final String registerCode;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: _kSlate200),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  tx.createdAt == null
                      ? '—'
                      : '${_fmtShort(tx.createdAt!)} ${_fmtTime(tx.createdAt!)}',
                  style: const TextStyle(
                      fontSize: 10.5, color: _kSlate600),
                ),
              ),
              Text(
                '+${_money(tx.amount)}',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: _kEmerald700),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  tx.studentName.isEmpty ? '—' : tx.studentName,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _kSlate800),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              _MethodBadge(method: tx.paymentMethod),
            ],
          ),
          if (tx.receiptNumber.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(tx.receiptNumber,
                  style: const TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      color: _kSlate400)),
            ),
          // ── Transferts d'allocation automatique liés ──
          if (tx.linkedTransfers.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _kViolet50.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Row(
                    children: <Widget>[
                      Icon(Icons.arrow_circle_down,
                          size: 11, color: _kViolet700),
                      SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'Transfert automatique vers caisse de destination',
                          style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: _kViolet700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  for (final FinanceCashRegistersTransfer t
                      in tx.linkedTransfers)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        children: <Widget>[
                          Text('→ ',
                              style: TextStyle(
                                  fontSize: 10.5, color: _kSlate400)),
                          _CodeChip(
                            code: t.toCode,
                            color: _kEmerald50,
                            textColor: _kEmerald700,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${t.toName} · ${_feeTypeLabel(_extractFeeType(t.reference))}',
                              style: const TextStyle(
                                  fontSize: 10.5, color: _kSlate700),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            '−${_money(t.amount)}',
                            style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: _kViolet700),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    'La caisse $registerCode conserve le cumul des paiements en ligne. Seule la caisse de destination est créditée du montant alloué.',
                    style: const TextStyle(
                        fontSize: 9,
                        fontStyle: FontStyle.italic,
                        color: _kSlate500),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MethodBadge extends StatelessWidget {
  const _MethodBadge({required this.method});

  final String method;

  @override
  Widget build(BuildContext context) {
    final Map<String, String> labels = const <String, String>{
      'CASH': '💵 Espèces',
      'FEDAPAY': '📱 FedaPay',
      'WIRE': '🏦 Virement',
      'MOBILE_MONEY': '📱 Mobile Money',
    };
    final Map<String, Color> bgs = const <String, Color>{
      'CASH': _kEmerald50,
      'FEDAPAY': _kViolet50,
      'WIRE': _kBlue50,
      'MOBILE_MONEY': _kOrange50,
    };
    final Map<String, Color> fgs = const <String, Color>{
      'CASH': _kEmerald700,
      'FEDAPAY': _kViolet700,
      'WIRE': _kBlue700,
      'MOBILE_MONEY': _kOrange700,
    };
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bgs[method] ?? _kSlate100,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        labels[method] ?? (method.isEmpty ? '—' : method),
        style: TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w600,
            color: fgs[method] ?? _kSlate600),
      ),
    );
  }
}

class _ExpenseDebitTile extends StatelessWidget {
  const _ExpenseDebitTile({required this.debit});

  final FinanceCashRegistersExpenseDebit debit;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _kRose50.withValues(alpha: 0.4),
        border: Border.all(color: _kRose200),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  debit.approvedAt == null
                      ? '—'
                      : _fmtShort(debit.approvedAt!),
                  style: const TextStyle(
                      fontSize: 10, color: _kSlate600),
                ),
                Text(
                  debit.description.isEmpty ? '—' : debit.description,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _kSlate800),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(debit.category.isEmpty ? '—' : debit.category,
                    style: const TextStyle(
                        fontSize: 10.5, color: _kSlate600)),
              ],
            ),
          ),
          Text(
            '−${_money(debit.amount)}',
            style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: _kRose700),
          ),
        ],
      ),
    );
  }
}

class _IncomingTransferTile extends StatelessWidget {
  const _IncomingTransferTile({required this.t});

  final FinanceCashRegistersTransfer t;

  @override
  Widget build(BuildContext context) {
    final String motif = t.isAuto
        ? '${_feeTypeLabel(_extractFeeType(t.reference))} · allocation automatique'
        : (t.note.isEmpty ? 'Transfert manuel' : t.note);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.isAuto ? _kViolet50.withValues(alpha: 0.4) : _kEmerald50.withValues(alpha: 0.3),
        border: Border.all(color: _kEmerald100),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  t.createdAt == null
                      ? '—'
                      : '${_fmtShort(t.createdAt!)} ${_fmtTime(t.createdAt!)}',
                  style: const TextStyle(
                      fontSize: 10.5, color: _kSlate600),
                ),
              ),
              Text(
                '+${_money(t.amount)}',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: _kEmerald700),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              _CodeChip(code: t.fromCode, color: _kRose50, textColor: _kRose700),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${t.fromName} — $motif',
                  style: const TextStyle(
                      fontSize: 11, color: _kSlate700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (t.reference.isNotEmpty)
            Text(t.reference,
                style: const TextStyle(
                    fontSize: 9,
                    fontFamily: 'monospace',
                    color: _kSlate400)),
        ],
      ),
    );
  }
}

class _OutgoingTransferTile extends StatelessWidget {
  const _OutgoingTransferTile({required this.t});

  final FinanceCashRegistersTransfer t;

  @override
  Widget build(BuildContext context) {
    final String motif = t.isAuto
        ? '${_feeTypeLabel(_extractFeeType(t.reference))} · allocation automatique'
        : (t.note.isEmpty ? 'Transfert manuel' : t.note);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.isAuto ? _kViolet50.withValues(alpha: 0.4) : _kRose50.withValues(alpha: 0.3),
        border: Border.all(color: _kRose200),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  t.createdAt == null
                      ? '—'
                      : '${_fmtShort(t.createdAt!)} ${_fmtTime(t.createdAt!)}',
                  style: const TextStyle(
                      fontSize: 10.5, color: _kSlate600),
                ),
              ),
              Text(
                '−${_money(t.amount)}',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: _kRose700),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              _CodeChip(code: t.toCode, color: _kEmerald50, textColor: _kEmerald700),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${t.toName} — $motif',
                  style: const TextStyle(
                      fontSize: 11, color: _kSlate700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (t.reference.isNotEmpty)
            Text(t.reference,
                style: const TextStyle(
                    fontSize: 9,
                    fontFamily: 'monospace',
                    color: _kSlate400)),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.icon,
    required this.fg,
    required this.onPressed,
    this.bg,
    this.border,
    this.busy = false,
  });

  final String label;
  final IconData icon;
  final Color fg;
  final Color? bg;
  final Color? border;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final Widget child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: bg ?? Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: bg == null
            ? Border.all(color: border ?? _kSlate300)
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 6),
          Text(label,
              style: TextStyle(
                  fontSize: 11.5, fontWeight: FontWeight.w700, color: fg)),
        ],
      ),
    );
    if (busy) {
      return Opacity(opacity: 0.6, child: child);
    }
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: child,
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheets — création / édition / fermeture / statistiques / transfert
// ═══════════════════════════════════════════════════════════════════════════
class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(title,
              style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: _kSlate900)),
        ),
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close, size: 20),
        ),
      ],
    );
  }
}

InputDecoration _fieldDecoration(String hint) => InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: Colors.white,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide:
            BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: HelmPalette.navySite),
      ),
    );

const TextStyle _kFieldLabel = TextStyle(
  fontSize: 12.5,
  fontWeight: FontWeight.w600,
  color: _kSlate800,
);

double? _parseAmount(String raw) {
  final String cleaned = raw.trim().replaceAll(' ', '');
  if (cleaned.isEmpty) return null;
  return double.tryParse(cleaned.replaceAll(',', '.'));
}

class _CreateSheet extends StatefulWidget {
  const _CreateSheet({required this.staff, required this.onSubmit});

  final List<FinanceCashRegistersStaff> staff;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_CreateSheet> createState() => _CreateSheetState();
}

class _CreateSheetState extends State<_CreateSheet> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final TextEditingController _location = TextEditingController();
  final TextEditingController _description = TextEditingController();
  final TextEditingController _opening = TextEditingController(text: '0');
  final TextEditingController _bankName = TextEditingController();
  final TextEditingController _bankAccount = TextEditingController();
  final TextEditingController _bankIban = TextEditingController();
  final TextEditingController _bankBranch = TextEditingController();
  final TextEditingController _bankContact = TextEditingController();
  String _responsibleUserId = '';
  String _bankAccountType = '';
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _location.dispose();
    _description.dispose();
    _opening.dispose();
    _bankName.dispose();
    _bankAccount.dispose();
    _bankIban.dispose();
    _bankBranch.dispose();
    _bankContact.dispose();
    super.dispose();
  }

  bool get _isBankCaisse =>
      _name.text.toLowerCase().contains('banque') ||
      _code.text.toUpperCase() == 'BANQUE';

  void _applyPredef(_PredefCaisse p) {
    setState(() {
      _name.text = p.name;
      _code.text = p.code;
      _location.text = p.location;
      _description.text = p.description;
    });
  }

  void _onNameChanged(String v) {
    for (final _PredefCaisse p in _predefinedCaisses) {
      if (p.name == v) {
        setState(() {
          _code.text = p.code;
          _location.text = p.location;
          _description.text = p.description;
        });
        return;
      }
    }
    setState(() {});
  }

  Future<void> _submit() async {
    if (_code.text.trim().isEmpty || _name.text.trim().isEmpty) {
      setState(() => _error = 'Code et nom sont requis');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final Map<String, dynamic> payload = <String, dynamic>{
      'code': _code.text.trim().toUpperCase(),
      'name': _name.text.trim(),
      'description': _description.text.trim(),
      'location': _location.text.trim(),
      'openingBalance': _parseAmount(_opening.text) ?? 0,
      if (_responsibleUserId.isNotEmpty)
        'responsibleUserId': _responsibleUserId,
    };
    if (_isBankCaisse) {
      if (_bankName.text.trim().isNotEmpty) {
        payload['bankName'] = _bankName.text.trim();
      }
      if (_bankAccount.text.trim().isNotEmpty) {
        payload['bankAccountNumber'] = _bankAccount.text.trim();
      }
      if (_bankIban.text.trim().isNotEmpty) {
        payload['bankIBAN'] = _bankIban.text.trim();
      }
      if (_bankBranch.text.trim().isNotEmpty) {
        payload['bankBranch'] = _bankBranch.text.trim();
      }
      if (_bankAccountType.isNotEmpty) {
        payload['bankAccountType'] = _bankAccountType;
      }
      if (_bankContact.text.trim().isNotEmpty) {
        payload['bankContact'] = _bankContact.text.trim();
      }
    }
    await widget.onSubmit(payload);
    if (mounted) setState(() => _submitting = false);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.88,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const _SheetHeader(title: 'Nouvelle caisse'),
                const SizedBox(height: 4),
                const Text('Nom de la caisse *', style: _kFieldLabel),
                const SizedBox(height: 6),
                TextField(
                  controller: _name,
                  onChanged: _onNameChanged,
                  decoration: _fieldDecoration(
                      'Sélectionnez un nom ou tapez le vôtre...'),
                ),
                const SizedBox(height: 8),
                // Suggestions prédéfinies (web : chips cliquables).
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final _PredefCaisse p in _predefinedCaisses)
                      GestureDetector(
                        onTap: () => _applyPredef(p),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: _name.text == p.name
                                ? _kIndigo600
                                : _kSlate100,
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: _name.text == p.name
                                  ? _kIndigo600
                                  : _kSlate200,
                            ),
                          ),
                          child: Text(
                            p.name,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: _name.text == p.name
                                  ? Colors.white
                                  : _kSlate600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  '💡 Cliquez sur un nom prédéfini pour auto-générer le code, l\'emplacement et la description.',
                  style: TextStyle(fontSize: 10.5, color: _kSlate400),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text('Code *', style: _kFieldLabel),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _code,
                            decoration: _fieldDecoration('ex: CAISSE-01'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text("Solde d'ouverture (XOF)",
                              style: _kFieldLabel),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _opening,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: _fieldDecoration('0'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('Emplacement', style: _kFieldLabel),
                const SizedBox(height: 6),
                TextField(
                  controller: _location,
                  decoration: _fieldDecoration("ex: Bureau d'accueil"),
                ),
                const SizedBox(height: 12),
                const Text('Responsable de la caisse', style: _kFieldLabel),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  value: _responsibleUserId,
                  decoration:
                      _fieldDecoration('— Aucun responsable assigné —'),
                  items: <DropdownMenuItem<String>>[
                    const DropdownMenuItem<String>(
                      value: '',
                      child: Text('— Aucun responsable assigné —',
                          style: TextStyle(fontSize: 12.5)),
                    ),
                    for (final FinanceCashRegistersStaff s in widget.staff)
                      DropdownMenuItem<String>(
                        value: s.id,
                        child: Text(s.label,
                            style: const TextStyle(fontSize: 12.5)),
                      ),
                  ],
                  onChanged: (String? v) =>
                      setState(() => _responsibleUserId = v ?? ''),
                ),
                const SizedBox(height: 6),
                const Text(
                  '💡 Le responsable est sélectionné parmi le staff administratif et de soutien (non-enseignant) du module RH.',
                  style: TextStyle(fontSize: 10.5, color: _kSlate400),
                ),
                const SizedBox(height: 12),
                const Text('Description', style: _kFieldLabel),
                const SizedBox(height: 6),
                TextField(
                  controller: _description,
                  decoration: _fieldDecoration('Description optionnelle'),
                ),
                if (_isBankCaisse) ...<Widget>[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _kAmber50,
                      border: Border.all(color: _kAmber200),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Row(
                          children: <Widget>[
                            Icon(Icons.account_balance,
                                size: 14, color: _kAmber600),
                            SizedBox(width: 6),
                            Text('Informations bancaires',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: _kAmber800)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _bankName,
                          decoration:
                              _fieldDecoration('ex: Ecobank Bénin'),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _bankAccount,
                          decoration:
                              _fieldDecoration('ex: 1234567890'),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _bankIban,
                          decoration:
                              _fieldDecoration('ex: BJ66 BJBJ 0100...'),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _bankBranch,
                          decoration:
                              _fieldDecoration('ex: Cotonou Centre'),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          value: _bankAccountType,
                          decoration: _fieldDecoration('— Choisir —'),
                          items: const <DropdownMenuItem<String>>[
                            DropdownMenuItem<String>(
                                value: '',
                                child: Text('— Choisir —',
                                    style: TextStyle(fontSize: 12.5))),
                            DropdownMenuItem<String>(
                                value: 'COURANT',
                                child: Text('Compte courant',
                                    style: TextStyle(fontSize: 12.5))),
                            DropdownMenuItem<String>(
                                value: 'EPARGNE',
                                child: Text('Compte épargne',
                                    style: TextStyle(fontSize: 12.5))),
                          ],
                          onChanged: (String? v) =>
                              setState(() => _bankAccountType = v ?? ''),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _bankContact,
                          decoration: _fieldDecoration(
                              'ex: M. Koffi — 01 97 12 34 56'),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(_error!,
                      style: const TextStyle(
                          fontSize: 12.5,
                          color: _kRed600,
                          fontWeight: FontWeight.w600)),
                ],
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _submitting
                            ? null
                            : () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          padding:
                              const EdgeInsets.symmetric(vertical: 13),
                          side: BorderSide(
                              color: HelmPalette.navySite
                                  .withValues(alpha: 0.25)),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        child: const Text('Annuler'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GradientButton(
                        label: 'Créer la caisse',
                        loading: _submitting,
                        onPressed: _submitting ? null : _submit,
                        height: 44,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({
    required this.register,
    required this.staff,
    required this.onSubmit,
  });

  final FinanceCashRegistersRegister register;
  final List<FinanceCashRegistersStaff> staff;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late final TextEditingController _name =
      TextEditingController(text: widget.register.name);
  late final TextEditingController _location =
      TextEditingController(text: widget.register.location);
  late final TextEditingController _description =
      TextEditingController(text: widget.register.description);
  late final TextEditingController _opening = TextEditingController(
      text: widget.register.openingBalance == 0
          ? '0'
          : _nf.format(widget.register.openingBalance.toInt()));
  late final TextEditingController _current = TextEditingController(
      text: widget.register.currentBalance == 0
          ? '0'
          : _nf.format(widget.register.currentBalance.toInt()));
  late final TextEditingController _bankName =
      TextEditingController(text: widget.register.bankName);
  late final TextEditingController _bankAccount =
      TextEditingController(text: widget.register.bankAccountNumber);
  late final TextEditingController _bankIban =
      TextEditingController(text: widget.register.bankIBAN);
  late final TextEditingController _bankBranch =
      TextEditingController(text: widget.register.bankBranch);
  late final TextEditingController _bankContact =
      TextEditingController(text: widget.register.bankContact);
  late String _responsibleUserId = widget.register.responsibleUserId;
  late String _bankAccountType = widget.register.bankAccountType;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _location.dispose();
    _description.dispose();
    _opening.dispose();
    _current.dispose();
    _bankName.dispose();
    _bankAccount.dispose();
    _bankIban.dispose();
    _bankBranch.dispose();
    _bankContact.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    // Payload identique au handleUpdate web.
    final Map<String, dynamic> payload = <String, dynamic>{
      'name': _name.text,
      'description': _description.text,
      'location': _location.text,
      'openingBalance': _parseAmount(_opening.text) ?? 0,
      'currentBalance': _parseAmount(_current.text) ?? 0,
    };
    if (_responsibleUserId.isNotEmpty) {
      payload['responsibleUserId'] = _responsibleUserId;
    }
    if (widget.register.isBank) {
      if (_bankName.text.trim().isNotEmpty) {
        payload['bankName'] = _bankName.text.trim();
      }
      if (_bankAccount.text.trim().isNotEmpty) {
        payload['bankAccountNumber'] = _bankAccount.text.trim();
      }
      if (_bankIban.text.trim().isNotEmpty) {
        payload['bankIBAN'] = _bankIban.text.trim();
      }
      if (_bankBranch.text.trim().isNotEmpty) {
        payload['bankBranch'] = _bankBranch.text.trim();
      }
      if (_bankAccountType.isNotEmpty) {
        payload['bankAccountType'] = _bankAccountType;
      }
      if (_bankContact.text.trim().isNotEmpty) {
        payload['bankContact'] = _bankContact.text.trim();
      }
    }
    await widget.onSubmit(payload);
    if (mounted) setState(() => _submitting = false);
  }

  @override
  Widget build(BuildContext context) {
    final FinanceCashRegistersRegister r = widget.register;
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.88,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _SheetHeader(
                    title: 'Modifier la caisse ${r.code}'),
                const SizedBox(height: 4),
                const Text('Nom de la caisse *', style: _kFieldLabel),
                const SizedBox(height: 6),
                TextField(controller: _name, decoration: _fieldDecoration('Nom')),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text("Solde d'ouverture (XOF)",
                              style: _kFieldLabel),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _opening,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: _fieldDecoration('0'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text('Solde courant (XOF)',
                              style: _kFieldLabel),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _current,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: _fieldDecoration('0'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('Emplacement', style: _kFieldLabel),
                const SizedBox(height: 6),
                TextField(controller: _location, decoration: _fieldDecoration('Emplacement')),
                const SizedBox(height: 12),
                const Text('Responsable de la caisse', style: _kFieldLabel),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  value: _responsibleUserId,
                  decoration:
                      _fieldDecoration('— Aucun responsable assigné —'),
                  items: <DropdownMenuItem<String>>[
                    const DropdownMenuItem<String>(
                      value: '',
                      child: Text('— Aucun responsable assigné —',
                          style: TextStyle(fontSize: 12.5)),
                    ),
                    for (final FinanceCashRegistersStaff s in widget.staff)
                      DropdownMenuItem<String>(
                        value: s.id,
                        child: Text(s.label,
                            style: const TextStyle(fontSize: 12.5)),
                      ),
                  ],
                  onChanged: (String? v) =>
                      setState(() => _responsibleUserId = v ?? ''),
                ),
                const SizedBox(height: 12),
                const Text('Description', style: _kFieldLabel),
                const SizedBox(height: 6),
                TextField(controller: _description, decoration: _fieldDecoration('Description')),
                if (r.isBank) ...<Widget>[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _kAmber50,
                      border: Border.all(color: _kAmber200),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Row(
                          children: <Widget>[
                            Icon(Icons.account_balance,
                                size: 14, color: _kAmber600),
                            SizedBox(width: 6),
                            Text('Informations bancaires',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: _kAmber800)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(controller: _bankName, decoration: _fieldDecoration('Nom de la banque')),
                        const SizedBox(height: 8),
                        TextField(controller: _bankAccount, decoration: _fieldDecoration('N° de compte')),
                        const SizedBox(height: 8),
                        TextField(controller: _bankIban, decoration: _fieldDecoration('IBAN')),
                        const SizedBox(height: 8),
                        TextField(controller: _bankBranch, decoration: _fieldDecoration('Agence')),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          value: _bankAccountType,
                          decoration: _fieldDecoration('— Choisir —'),
                          items: const <DropdownMenuItem<String>>[
                            DropdownMenuItem<String>(
                                value: '',
                                child: Text('— Choisir —',
                                    style: TextStyle(fontSize: 12.5))),
                            DropdownMenuItem<String>(
                                value: 'COURANT',
                                child: Text('Compte courant',
                                    style: TextStyle(fontSize: 12.5))),
                            DropdownMenuItem<String>(
                                value: 'EPARGNE',
                                child: Text('Compte épargne',
                                    style: TextStyle(fontSize: 12.5))),
                          ],
                          onChanged: (String? v) =>
                              setState(() => _bankAccountType = v ?? ''),
                        ),
                        const SizedBox(height: 8),
                        TextField(controller: _bankContact, decoration: _fieldDecoration('Contact gestionnaire')),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _kSlate100.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: <Widget>[
                      _readOnlyInfo('Ouverte le :',
                          r.openedAt == null ? '—' : _fmtDateTime(r.openedAt!)),
                      _readOnlyInfo('Fermée le :',
                          r.closedAt == null ? '—' : _fmtDateTime(r.closedAt!)),
                      _readOnlyInfo(
                          'Ouv. par :',
                          r.openedBy == null
                              ? '—'
                              : r.openedBy!.fullName),
                      _readOnlyInfo(
                          'Ferm. par :',
                          r.closedBy == null
                              ? '—'
                              : r.closedBy!.fullName),
                    ],
                  ),
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(_error!,
                      style: const TextStyle(
                          fontSize: 12.5,
                          color: _kRed600,
                          fontWeight: FontWeight.w600)),
                ],
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _submitting
                            ? null
                            : () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          padding:
                              const EdgeInsets.symmetric(vertical: 13),
                          side: BorderSide(
                              color: HelmPalette.navySite
                                  .withValues(alpha: 0.25)),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        child: const Text('Annuler'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GradientButton(
                        label: 'Enregistrer',
                        loading: _submitting,
                        onPressed: _submitting ? null : _submit,
                        height: 44,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _readOnlyInfo(String label, String value) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 3),
    child: Row(
      children: <Widget>[
        Text('$label ',
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: _kSlate600)),
        Expanded(
          child: Text(value,
              style: const TextStyle(fontSize: 11, color: _kSlate600)),
        ),
      ],
    ),
  );
}

/// Sheet de fermeture — solde théorique + solde physique compté.
class _CloseSheet extends StatefulWidget {
  const _CloseSheet({required this.register});

  final FinanceCashRegistersRegister register;

  @override
  State<_CloseSheet> createState() => _CloseSheetState();
}

class _CloseSheetState extends State<_CloseSheet> {
  late final TextEditingController _counted = TextEditingController(
      text: widget.register.currentBalance == 0
          ? '0'
          : _nf.format(widget.register.currentBalance.toInt()));
  bool _submitting = false;

  @override
  void dispose() {
    _counted.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _submitting = true);
    final double? value = _parseAmount(_counted.text);
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final FinanceCashRegistersRegister r = widget.register;
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _SheetHeader(title: 'Fermer la caisse ${r.code}'),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _kSlate100.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        const Text('Solde théorique :',
                            style: TextStyle(
                                fontSize: 12, color: _kSlate500)),
                        Text(
                            _money(r.currentBalance),
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: _kSlate800)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Dernière ouverture : ${r.openedAt == null ? '-' : _fmtDateTime(r.openedAt!)}',
                      style: const TextStyle(
                          fontSize: 10.5, color: _kSlate400),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const Text('Solde physique compté (XOF)', style: _kFieldLabel),
              const SizedBox(height: 6),
              TextField(
                controller: _counted,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: _fieldDecoration('Saisir le montant compté en caisse'),
              ),
              const SizedBox(height: 6),
              const Text(
                'Un écart sera signalé si le montant ne correspond pas au solde théorique.',
                style: TextStyle(fontSize: 10.5, color: _kSlate500),
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _submitting
                          ? null
                          : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding:
                            const EdgeInsets.symmetric(vertical: 13),
                        side: BorderSide(
                            color: HelmPalette.navySite
                                .withValues(alpha: 0.25)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('Annuler'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GradientButton(
                      label: 'Fermer la caisse',
                      loading: _submitting,
                      onPressed: _submitting ? null : _submit,
                      height: 44,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sheet statistiques d'une caisse (web : statsModal).
class _StatsSheet extends StatelessWidget {
  const _StatsSheet({
    required this.code,
    required this.name,
    required this.stats,
  });

  final String code;
  final String name;
  final Map<String, dynamic> stats;

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> byDirection =
        _list(stats['byDirection']).whereType<Map<String, dynamic>>().toList();
    final List<Map<String, dynamic>> evolution =
        _list(stats['evolution']).whereType<Map<String, dynamic>>().toList();
    final Map<String, dynamic> register = _map(stats['register']);
    double maxDirection = 1;
    for (final Map<String, dynamic> d in byDirection) {
      if (_m(d['total']) > maxDirection) maxDirection = _m(d['total']);
    }
    double maxEvolution = 1;
    for (final Map<String, dynamic> e in evolution) {
      if (_m(e['credit']) > maxEvolution) maxEvolution = _m(e['credit']);
      if (_m(e['debit']) > maxEvolution) maxEvolution = _m(e['debit']);
    }
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _SheetHeader(
                  title: 'Statistiques — $code $name'),
              const SizedBox(height: 10),
              // KPIs principaux
              Row(
                children: <Widget>[
                  Expanded(
                    child: _StatsTile(
                      label: 'Volume total',
                      value: _money(_m(stats['totalVolume'])),
                      bg: _kEmerald50,
                      valueColor: _kEmerald700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _StatsTile(
                      label: 'Annulations',
                      value: _money(_m(stats['reversalVolume'])),
                      bg: _kRose50,
                      valueColor: _kRed700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _StatsTile(
                      label: 'Volume net',
                      value: _money(_m(stats['netVolume'])),
                      bg: _kBlue50,
                      valueColor: _kBlue700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _StatsTile(
                      label: 'Transactions',
                      value: '${_i(stats['totalTransactions'])}',
                      bg: _kIndigo50,
                      valueColor: _kIndigo700,
                      sub: 'opérations',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Transferts in/out
              Row(
                children: <Widget>[
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _kEmerald50,
                        border: Border.all(color: _kEmerald100),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text('Transferts entrants',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: _kEmerald700)),
                          Text('${_i(stats['transfersIn'])}',
                              style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                  color: _kEmerald700)),
                          Text(
                              '${_money(_m(stats['totalIn']))} reçus',
                              style: const TextStyle(
                                  fontSize: 9.5, color: _kEmerald600)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _kRose50,
                        border: Border.all(color: _kRose200),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text('Transferts sortants',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: _kRose700)),
                          Text('${_i(stats['transfersOut'])}',
                              style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                  color: _kRose700)),
                          Text(
                              '${_money(_m(stats['totalOut']))} envoyés',
                              style: const TextStyle(
                                  fontSize: 9.5, color: _kRose600)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              // Répartition par direction
              if (byDirection.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _kSlate100.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text('Répartition par direction',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: _kSlate700)),
                      const SizedBox(height: 10),
                      for (final Map<String, dynamic> d in byDirection)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Column(
                            children: <Widget>[
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: <Widget>[
                                  Text(
                                    d['direction'] == 'CREDIT'
                                        ? 'Crédit (entrées)'
                                        : d['direction'] == 'DEBIT'
                                            ? 'Débit (sorties)'
                                            : 'Neutre',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: _kSlate700),
                                  ),
                                  Text(
                                    '${_i(d['count'])} tx · ${_money(_m(d['total']))}',
                                    style: const TextStyle(
                                        fontSize: 10.5,
                                        color: _kSlate500),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(99),
                                child: Container(
                                  height: 8,
                                  color: _kSlate200,
                                  child: TweenAnimationBuilder<double>(
                                    tween: Tween<double>(
                                      begin: 0,
                                      end: (_m(d['total']) / maxDirection)
                                          .clamp(0.0, 1.0),
                                    ),
                                    duration: HelmMotion.slow,
                                    curve: HelmMotion.ease,
                                    builder: (BuildContext c, double t, _) =>
                                        FractionallySizedBox(
                                      alignment: Alignment.centerLeft,
                                      widthFactor: t,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: d['direction'] == 'CREDIT'
                                              ? _kEmerald500Bar
                                              : d['direction'] == 'DEBIT'
                                                  ? _kRose500Bar
                                                  : _kSlate400,
                                          borderRadius:
                                              BorderRadius.circular(99),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              // Évolution 7 jours
              if (evolution.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _kSlate100.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text('Évolution sur 7 jours',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: _kSlate700)),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 110,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            for (final Map<String, dynamic> e in evolution)
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: <Widget>[
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: <Widget>[
                                        _Bar(
                                          fraction:
                                              _m(e['credit']) / maxEvolution,
                                          color: _kEmerald500Bar,
                                        ),
                                        const SizedBox(width: 2),
                                        _Bar(
                                          fraction:
                                              _m(e['debit']) / maxEvolution,
                                          color: _kRose500Bar,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _dayLabel(_s(e['date'])),
                                      style: const TextStyle(
                                          fontSize: 8.5,
                                          color: _kSlate500),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: const <Widget>[
                          _LegendItem(
                              color: _kEmerald500Bar, label: 'Crédit'),
                          SizedBox(width: 16),
                          _LegendItem(color: _kRose500Bar, label: 'Débit'),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              // Solde courant
              if (register.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: <Color>[_kIndigo600, Color(0xFF8B5CF6)],
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('SOLDE COURANT DE LA CAISSE',
                          style: TextStyle(
                              fontSize: 9.5,
                              letterSpacing: 1,
                              color: Colors.white.withValues(alpha: 0.8),
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(_money(_m(register['currentBalance'])),
                          style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              color: Colors.white)),
                      Text(
                        _b(register['isOpen'])
                            ? '🟢 Caisse ouverte'
                            : '🔴 Caisse fermée',
                        style: TextStyle(
                            fontSize: 11,
                            color: Colors.white.withValues(alpha: 0.8)),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  side: BorderSide(
                      color: HelmPalette.navySite.withValues(alpha: 0.25)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Fermer'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _dayLabel(String iso) {
    final DateTime? d = DateTime.tryParse(iso);
    return d == null ? iso : _fmtShort(d);
  }
}

class _StatsTile extends StatelessWidget {
  const _StatsTile({
    required this.label,
    required this.value,
    required this.bg,
    required this.valueColor,
    this.sub,
  });

  final String label;
  final String value;
  final Color bg;
  final Color valueColor;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label.toUpperCase(),
              style: TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: valueColor.withValues(alpha: 0.8))),
          const SizedBox(height: 2),
          Text(value,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: valueColor)),
          if (sub != null)
            Text(sub!,
                style: TextStyle(
                    fontSize: 9, color: valueColor.withValues(alpha: 0.7))),
        ],
      ),
    );
  }
}

/// Sheet transfert inter-caisses (web : transferModal).
class _TransferSheet extends StatefulWidget {
  const _TransferSheet({
    required this.registers,
    required this.initialFromId,
    required this.onSubmit,
    this.initialToId = '',
    this.initialNote = '',
  });

  final List<FinanceCashRegistersRegister> registers;
  final String initialFromId;
  final String initialToId;
  final String initialNote;
  final Future<void> Function(String fromId, String toId, double amount,
      String note) onSubmit;

  @override
  State<_TransferSheet> createState() => _TransferSheetState();
}

class _TransferSheetState extends State<_TransferSheet> {
  late String _fromId = widget.initialFromId;
  late String _toId = widget.initialToId;
  late final TextEditingController _amount = TextEditingController();
  late final TextEditingController _note =
      TextEditingController(text: widget.initialNote);
  bool _pending = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  List<FinanceCashRegistersRegister> get _openRegisters => widget.registers
      .where((FinanceCashRegistersRegister r) => r.isOpen && r.isActive)
      .toList();

  FinanceCashRegistersRegister? _byId(String id) {
    for (final FinanceCashRegistersRegister r in widget.registers) {
      if (r.id == id) return r;
    }
    return null;
  }

  Future<void> _submit() async {
    if (_fromId.isEmpty || _toId.isEmpty) {
      setState(() => _error = 'Sélectionnez les caisses source et cible');
      return;
    }
    if (_fromId == _toId) {
      setState(
          () => _error = 'Les caisses source et cible doivent être différentes');
      return;
    }
    final double amount = double.tryParse(
            _amount.text.trim().replaceAll(' ', '').replaceAll(',', '.')) ??
        -1;
    if (amount.isNaN || amount <= 0) {
      setState(() => _error = 'Montant invalide');
      return;
    }
    setState(() {
      _pending = true;
      _error = null;
    });
    await widget.onSubmit(_fromId, _toId, amount, _note.text.trim());
    if (mounted) setState(() => _pending = false);
  }

  @override
  Widget build(BuildContext context) {
    final FinanceCashRegistersRegister? from = _byId(_fromId);
    double? afterBalance;
    if (from != null && _amount.text.trim().isNotEmpty) {
      final double? amt = double.tryParse(
          _amount.text.trim().replaceAll(' ', '').replaceAll(',', '.'));
      if (amt != null) afterBalance = from.currentBalance - amt;
    }
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(Icons.swap_horiz,
                      size: 18, color: _kIndigo600),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Transfert entre caisses',
                        style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: _kSlate900)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              const Text('Caisse source (débit)', style: _kFieldLabel),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                value: _fromId,
                decoration: _fieldDecoration('— Sélectionner —'),
                items: <DropdownMenuItem<String>>[
                  const DropdownMenuItem<String>(
                      value: '',
                      child: Text('— Sélectionner —',
                          style: TextStyle(fontSize: 12.5))),
                  for (final FinanceCashRegistersRegister r in _openRegisters)
                    DropdownMenuItem<String>(
                      value: r.id,
                      child: Text(
                        '${r.code} — ${r.name} (Solde: ${_money(r.currentBalance)})',
                        style: const TextStyle(fontSize: 12.5),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (String? v) => setState(() => _fromId = v ?? ''),
              ),
              const SizedBox(height: 12),
              const Center(
                child: Icon(Icons.south_east, size: 20, color: _kIndigo600),
              ),
              const SizedBox(height: 8),
              const Text('Caisse cible (crédit)', style: _kFieldLabel),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                value: _toId,
                decoration: _fieldDecoration('— Sélectionner —'),
                items: <DropdownMenuItem<String>>[
                  const DropdownMenuItem<String>(
                      value: '',
                      child: Text('— Sélectionner —',
                          style: TextStyle(fontSize: 12.5))),
                  for (final FinanceCashRegistersRegister r in _openRegisters)
                    if (r.id != _fromId)
                      DropdownMenuItem<String>(
                        value: r.id,
                        child: Text(
                          '${r.code} — ${r.name} (Solde: ${_money(r.currentBalance)})',
                          style: const TextStyle(fontSize: 12.5),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                ],
                onChanged: (String? v) => setState(() => _toId = v ?? ''),
              ),
              const SizedBox(height: 12),
              const Text('Montant à transférer (XOF)', style: _kFieldLabel),
              const SizedBox(height: 6),
              TextField(
                controller: _amount,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: _fieldDecoration('Ex: 50000'),
                onChanged: (_) => setState(() {}),
              ),
              if (afterBalance != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Solde source après transfert : ${_money(afterBalance)}',
                    style:
                        const TextStyle(fontSize: 10.5, color: _kSlate500),
                  ),
                ),
              const SizedBox(height: 12),
              const Text('Note (optionnel)', style: _kFieldLabel),
              const SizedBox(height: 6),
              TextField(
                controller: _note,
                decoration:
                    _fieldDecoration('Ex: Approvisionnement caisse cantine'),
              ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(_error!,
                    style: const TextStyle(
                        fontSize: 12.5,
                        color: _kRed600,
                        fontWeight: FontWeight.w600)),
              ],
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _pending
                          ? null
                          : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding:
                            const EdgeInsets.symmetric(vertical: 13),
                        side: BorderSide(
                            color: HelmPalette.navySite
                                .withValues(alpha: 0.25)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('Annuler'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GradientButton(
                      label: 'Transférer',
                      icon: Icons.send,
                      loading: _pending,
                      onPressed:
                          (_pending || _fromId.isEmpty || _toId.isEmpty ||
                                  _amount.text.trim().isEmpty)
                              ? null
                              : _submit,
                      height: 44,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
