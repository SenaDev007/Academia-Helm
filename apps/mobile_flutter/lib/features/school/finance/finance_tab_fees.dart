import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Finances & Économat — Onglet « Configuration des frais ».
// Réplique 1:1 de `FeeStructuresContent.tsx` + `FeeStructureModal.tsx` +
// `FeeOverrideModal.tsx` (web).
//
// Endpoints NestJS (le BFF web `/api/*` est un proxy pur — mobile = direct) :
//   • GET    /finance/fee-structures?academicYearId[&levelId&classId&feeType]
//   • POST   /finance/fee-structures                     (création, même groupée)
//   • PATCH  /finance/fee-structures/{id}                (édition)
//   • DELETE /finance/fee-structures/{id}                (suppression)
//   • POST   /finance/fee-structures/bulk-delete  {ids}  (suppression multiple)
//   • POST   /finance/fee-structures/copy-to-year {from,to}
//   • POST   /finance/fee-structures/override     {studentId, feeStructureId,
//                                                  customAmount, reason}
//   • GET    /school-levels                              (filtres + modales)
//   • GET    /pedagogy/academic-structure/classes?academicYearId=…
//            (proxy web /api/academic-classes — classes OFFICIELLES)
//   • GET    /settings/academic-years                    (copie inter-années)
//   • GET    /finance/accounts?academicYearId&limit=9999[&classId]
//            (personnalisation élève — route NestJS réelle ; le BFF web
//            réécrit /api/finance/student-accounts vers /finance/accounts)
// ═══════════════════════════════════════════════════════════════════════════

final NumberFormat _kNum = NumberFormat.decimalPattern('fr');

String _fmtMoney(num v) => '${_kNum.format(v)} F CFA';

// ── Types de frais proposés à la création (exact web — CANTEEN/OTHER retirés) ──
const List<({String value, String label})> _kFeeTypes = <({String value, String label})>[
  (value: 'INSCRIPTION', label: 'Inscription'),
  (value: 'REINSCRIPTION', label: 'Réinscription'),
  (value: 'TUITION', label: 'Scolarité'),
  (value: 'EXAMEN', label: 'Frais d\u2019examen'),
  (value: 'GENERAL', label: 'Frais généraux'),
];

/// Libellés d'affichage — inclut les types legacy (structures historiques).
const Map<String, String> _kFeeTypeLabels = <String, String>{
  'INSCRIPTION': 'Inscription',
  'REINSCRIPTION': 'Réinscription',
  'TUITION': 'Scolarité',
  'CANTEEN': 'Cantine',
  'EXAMEN': 'Frais d\u2019examen',
  'GENERAL': 'Frais généraux',
  'OTHER': 'Autre',
};

/// Ordre pédagogique des classes (copie exacte de `classOrder` web).
int _classOrder(String name) {
  final String n = name.trim().toUpperCase();
  if (n == 'MATERNELLE 1' || n == 'M1' || n == 'MAT1') return 0;
  if (n == 'MATERNELLE 2' || n == 'M2' || n == 'MAT2') return 1;
  if (n == 'CI') return 10;
  if (n == 'CP') return 11;
  if (n == 'CE1') return 12;
  if (n == 'CE2') return 13;
  if (n == 'CM1') return 14;
  if (n == 'CM2') return 15;
  if (n == '6E' || n == '6ÈME' || n == '6EME') return 20;
  if (n == '5E' || n == '5ÈME' || n == '5EME') return 21;
  if (n == '4E' || n == '4ÈME' || n == '4EME') return 22;
  if (n == '3E' || n == '3ÈME' || n == '3EME') return 23;
  if (n == '2NDE') return 24;
  if (n == '1ERE' || n == '1ÈRE') return 25;
  if (n == 'TERMINALE' || n == 'TLE') return 26;
  return 100 + (name.isEmpty ? 0 : name.codeUnitAt(0));
}

/// Préfixe du nom auto-généré selon le type (copie `feeTypePrefix` web).
String _feeTypePrefix(String feeType, String customLabel) {
  switch (feeType) {
    case 'INSCRIPTION':
      return 'Frais d\u2019inscription';
    case 'REINSCRIPTION':
      return 'Frais de réinscription';
    case 'TUITION':
      return 'Frais de scolarité';
    case 'CANTEEN':
      return 'Frais de cantine';
    case 'EXAMEN':
      return 'Frais d\u2019examen';
    case 'GENERAL':
      return 'Frais généraux';
    case 'OTHER':
      return customLabel.trim().isNotEmpty
          ? 'Frais de ${customLabel.trim()}'
          : 'Frais personnalisé';
    default:
      return 'Frais';
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Onglet public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceFeesTab extends ConsumerStatefulWidget {
  const FinanceFeesTab({super.key});

  @override
  ConsumerState<FinanceFeesTab> createState() => _FinanceFeesTabState();
}

class _FinanceFeesTabState extends ConsumerState<FinanceFeesTab> {
  final _FeesRepository _repo = _FeesRepository(null);

  bool _loading = true;
  String? _error;
  bool _busy = false; // mutation en cours (création/update/suppression)
  String _yearId = '';

  List<_Fee> _fees = const <_Fee>[];
  List<_Level> _levels = const <_Level>[];
  List<_Cls> _classes = const <_Cls>[];
  List<_YearOpt> _years = const <_YearOpt>[];

  // Filtres (ids web : niveau = education_levels UUID, converti en schoolLevelId
  // pour l'appel API — même mécanique que le web).
  String _filterLevelId = '';
  String _filterClassId = '';
  String _filterFeeType = '';

  // Sélection multiple (suppression en masse — Task 24 web).
  final Set<String> _selectedIds = <String>{};

  @override
  void initState() {
    super.initState();
    _repo.attach(ref.read(apiClientProvider).dio);
    _load();
  }

  // ── Mapping education_levels UUID → school_levels UUID (comme le web) ──
  Map<String, String> get _eduToSchoolLevelMap {
    final Map<String, String> map = <String, String>{};
    for (final _Level l in _levels) {
      if (l.schoolLevelId.isNotEmpty) map[l.id] = l.schoolLevelId;
    }
    return map;
  }

  // ── Classes officielles triées puis filtrées par niveau (logique web) ──
  List<_Cls> get _sortedClasses {
    final List<_Cls> sorted = List<_Cls>.from(_classes)
      ..sort((_Cls a, _Cls b) => _classOrder(a.name).compareTo(_classOrder(b.name)));
    return sorted;
  }

  List<_Cls> get _filteredSortedClasses {
    final List<_Cls> sorted = _sortedClasses;
    if (_filterLevelId.isEmpty) return sorted;
    _Level? selected;
    for (final _Level l in _levels) {
      if (l.id == _filterLevelId) selected = l;
    }
    if (selected == null) return sorted;
    final String levelCode = selected.code.toLowerCase();
    final String levelLabel = selected.label.toLowerCase();
    return sorted.where((_Cls c) {
      final String levelName = c.levelName.toLowerCase();
      final String classLevelCode = c.levelCode.toLowerCase();
      return levelName == levelCode ||
          levelName == levelLabel ||
          classLevelCode == levelCode ||
          classLevelCode == levelLabel ||
          (selected!.schoolLevelId.isNotEmpty &&
              c.schoolLevelId == selected.schoolLevelId);
    }).toList();
  }

  // ── Tri des structures : niveau → classe → nom (Task 27 web) ──
  int _levelSortKey(_Fee s) {
    final String code = s.levelCode.toUpperCase();
    if (code.contains('MATERNELLE')) return 1;
    if (code.contains('PRIMAIRE')) return 2;
    if (code.contains('SECONDAIRE')) return 3;
    return 99;
  }

  String _classDisplay(_Fee s) {
    if (s.academicClassName.isNotEmpty) return s.academicClassName;
    if (s.className.isNotEmpty) return s.className;
    final String classId = s.academicClassId.isNotEmpty ? s.academicClassId : s.classId;
    if (classId.isNotEmpty) {
      for (final _Cls c in _classes) {
        if (c.id == classId) return c.name;
      }
    }
    return '—';
  }

  String _feeDisplayName(_Fee s) {
    final String baseName = s.name;
    final String classId =
        s.academicClassId.isNotEmpty ? s.academicClassId : s.classId;
    if (classId.isEmpty) return baseName;
    String className = s.academicClassName.isNotEmpty
        ? s.academicClassName
        : s.className;
    if (className.isEmpty) {
      for (final _Cls c in _classes) {
        if (c.id == classId) className = c.name;
      }
    }
    if (className.isEmpty || baseName.contains(className)) return baseName;
    return '$baseName — $className';
  }

  List<_Fee> get _sortedStructures {
    final List<_Fee> list = List<_Fee>.from(_fees)
      ..sort((_Fee a, _Fee b) {
        final int lvlA = _levelSortKey(a);
        final int lvlB = _levelSortKey(b);
        if (lvlA != lvlB) return lvlA.compareTo(lvlB);
        final String clsA = _classDisplay(a);
        final String clsB = _classDisplay(b);
        if (clsA != clsB) return clsA.compareTo(clsB);
        return a.name.compareTo(b.name);
      });
    return list;
  }

  String _feeTypeLabel(String t) =>
      _kFeeTypeLabels[t] ?? (t.isEmpty ? '—' : t);

  // ─────────────────────────────────────────────────────────────────────────
  // Chargement
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String? enriched = ref.read(authControllerProvider).tenant?.academicYearId;
      String year = (enriched != null && enriched.isNotEmpty) ? enriched : '';
      if (year.isEmpty) year = await _repo.activeYearId() ?? '';
      if (!mounted) return;
      if (year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      _yearId = year;

      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo.schoolLevels(),
        _repo.officialClasses(year),
        _repo.academicYears(),
      ]);
      final List<_Level> levels = res[0] as List<_Level>;
      final List<_Cls> classes = res[1] as List<_Cls>;
      final List<_YearOpt> years = res[2] as List<_YearOpt>;

      final List<_Fee> fees = await _fetchStructures(levels);
      if (!mounted) return;
      setState(() {
        _levels = levels;
        _classes = classes;
        _years = years;
        _fees = fees;
        _loading = false;
        if (fees.isEmpty && levels.isEmpty && classes.isEmpty) {
          _error = 'Impossible de charger la configuration des frais — vérifiez la connexion puis réessayez.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _FeesRepository.messageOf(e);
      });
    }
  }

  Future<List<_Fee>> _fetchStructures(List<_Level> levels) async {
    final Map<String, String> map = <String, String>{};
    for (final _Level l in levels) {
      if (l.schoolLevelId.isNotEmpty) map[l.id] = l.schoolLevelId;
    }
    String? levelIdParam;
    if (_filterLevelId.isNotEmpty) levelIdParam = map[_filterLevelId];
    return _repo.feeStructures(
      _yearId,
      levelId: levelIdParam,
      classId: _filterClassId.isEmpty ? null : _filterClassId,
      feeType: _filterFeeType.isEmpty ? null : _filterFeeType,
    );
  }

  Future<void> _reloadStructures() async {
    final List<_Fee> fees = await _fetchStructures(_levels);
    if (!mounted) return;
    setState(() => _fees = fees);
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? HelmPalette.crimson600 : HelmPalette.emeraldDeep,
    ));
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Actions — même comportement / mêmes payloads que le web
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _openNewFee() async {
    final Map<String, dynamic>? body = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _FeeFormSheet(
        academicYearId: _yearId,
        levels: _levels,
        classes: _sortedClasses,
        isEdit: false,
      ),
    );
    if (body == null) return;
    await _create(body);
  }

  Future<void> _openEditFee(_Fee fee) async {
    final Map<String, dynamic>? body = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _FeeFormSheet(
        academicYearId: _yearId,
        levels: _levels,
        classes: _sortedClasses,
        isEdit: true,
        initial: fee,
      ),
    );
    if (body == null) return;
    await _update(fee.id, body);
  }

  Future<void> _create(Map<String, dynamic> body) async {
    if (_busy) return; // anti double-clic (fix web « frais en double »)
    setState(() => _busy = true);
    final Map<String, String> map = _eduToSchoolLevelMap;
    final String? convertedLevelId =
        body['levelId'] != null ? map[body['levelId'].toString()] : null;
    try {
      final dynamic rawClassIds = body['classIds'];
      if (rawClassIds is List && rawClassIds.isNotEmpty) {
        // Création groupée : un frais par classe (créations parallèles web).
        final Map<String, dynamic> basePayload = <String, dynamic>{
          'academicYearId': _yearId,
          'name': body['name'],
          'feeType': body['feeType'],
          if (body['customFeeTypeLabel'] != null)
            'customFeeTypeLabel': body['customFeeTypeLabel'],
          'totalAmount': body['totalAmount'],
          'isInstallment': body['isInstallment'],
          'isMandatory': body['isMandatory'],
          'levelId': convertedLevelId,
          if (body['installments'] != null) 'installments': body['installments'],
        };
        final List<({bool ok, String error})> results = await Future.wait(
          rawClassIds.map((dynamic cid) => _repo.createFeeStructure(<String, dynamic>{
                ...basePayload,
                'academicClassId': cid.toString(),
              })),
        );
        final int successCount = results.where((({bool ok, String error}) r) => r.ok).length;
        final int failCount = results.length - successCount;
        String lastError = '';
        for (final ({bool ok, String error}) r in results) {
          if (!r.ok) lastError = r.error;
        }
        if (failCount == 0) {
          _snack('✅ Configuration réussie — $successCount frais créés avec succès '
              '(un par classe sélectionnée). Les comptes élèves concernés sont mis '
              'à jour dans quelques secondes.');
        } else if (successCount == 0) {
          _snack('❌ Échec de la configuration — échec sur les $failCount classe(s). '
              '$lastError', error: true);
        } else {
          _snack('⚠️ Configuration partielle — $successCount créés, $failCount en '
              'échec sur ${rawClassIds.length} classes. $lastError', error: true);
        }
        await _reloadStructures();
      } else {
        // Création unique (niveau ou classe unique).
        final Map<String, dynamic> payload = <String, dynamic>{
          ...body,
          'academicYearId': _yearId,
        };
        payload.remove('classIds');
        if (convertedLevelId != null) payload['levelId'] = convertedLevelId;
        final ({bool ok, String error}) r = await _repo.createFeeStructure(payload);
        if (r.ok) {
          _snack('✅ Frais configuré avec succès — les comptes élèves concernés '
              'sont mis à jour dans quelques secondes.');
        } else {
          _snack('❌ Erreur : ${r.error}', error: true);
        }
        await _reloadStructures();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _update(String id, Map<String, dynamic> body) async {
    if (_busy) return;
    setState(() => _busy = true);
    final Map<String, String> map = _eduToSchoolLevelMap;
    try {
      final Map<String, dynamic> payload = <String, dynamic>{...body};
      if (payload['levelId'] != null) {
        payload['levelId'] = map[payload['levelId'].toString()];
      }
      final dynamic rawClassIds = payload.remove('classIds');
      if (rawClassIds is List && rawClassIds.isNotEmpty) {
        // En édition : la 1ère classe du tableau devient academicClassId (web).
        payload['academicClassId'] = rawClassIds.first.toString();
      }
      final ({bool ok, String error}) r = await _repo.updateFeeStructure(id, payload);
      if (r.ok) {
        _snack('✅ Frais modifié avec succès — les comptes élèves concernés '
            'sont mis à jour dans quelques secondes.');
      } else {
        _snack('❌ Erreur : ${r.error}', error: true);
      }
      await _reloadStructures();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(_Fee fee) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ({bool ok, String error}) r = await _repo.deleteFeeStructure(fee.id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      _selectedIds.remove(fee.id);
      _snack('✅ Frais supprimé — les comptes élèves concernés sont mis à '
          'jour dans quelques secondes.');
      await _reloadStructures();
    } else {
      _snack('❌ Suppression impossible : ${r.error.isNotEmpty ? r.error : 'ce frais '
          'a des paiements liés et ne peut pas être supprimé.'}', error: true);
    }
  }

  Future<void> _bulkDelete() async {
    if (_selectedIds.isEmpty || _busy) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Supprimer la sélection',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
        ),
        content: Text(
          '${_selectedIds.length} frais seront supprimés DÉFINITIVEMENT de la base de données.',
          style: const TextStyle(fontSize: 12.5, height: 1.45, color: HelmPalette.graphite700),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: HelmPalette.crimson600),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    final _BulkDeleteResult r =
        await _repo.bulkDeleteFeeStructures(_selectedIds.toList());
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selectedIds.clear();
    });
    if (r.deleted > 0 && r.blocked == 0) {
      _snack('✅ ${r.deleted} frais supprimé(s) — les comptes élèves concernés '
          'sont mis à jour dans quelques secondes.');
    } else if (r.deleted > 0 && r.blocked > 0) {
      _snack('⚠️ Suppression partielle — ${r.deleted} supprimé(s), ${r.blocked} '
          'bloqué(s) (paiements liés).', error: true);
    } else if (r.deleted == 0 && r.blocked > 0) {
      _snack('❌ Aucune suppression — les ${r.blocked} frais sélectionnés ont des '
          'paiements liés et ne peuvent pas être supprimés.', error: true);
    } else {
      _snack('❌ Erreur : ${r.error}', error: true);
    }
    await _reloadStructures();
  }

  Future<void> _openCopyYear() async {
    final ({String from, String to})? sel = await showModalBottomSheet<({String from, String to})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.86,
            ),
            child: SingleChildScrollView(
              child: _CopyYearSheet(years: _years),
            ),
          ),
        ),
      ),
    );
    if (sel == null || sel.from.isEmpty || sel.to.isEmpty || sel.from == sel.to) return;
    setState(() => _busy = true);
    final ({bool ok, String error}) r = await _repo.copyFeeStructuresToYear(
      fromAcademicYearId: sel.from,
      toAcademicYearId: sel.to,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      _snack('✅ Frais copiés.');
      await _reloadStructures();
    } else {
      _snack('❌ Erreur : ${r.error}', error: true);
    }
  }

  Future<void> _openOverride() async {
    final Map<String, dynamic>? payload = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _OverrideSheet(
        academicYearId: _yearId,
        repository: _repo,
        structures: _sortedStructures,
        levels: _levels,
        classes: _sortedClasses,
        feeDisplayName: _feeDisplayName,
      ),
    );
    if (payload == null) return;
    if (_busy) return;
    setState(() => _busy = true);
    final ({bool ok, String error}) r = await _repo.overrideFeeStructure(payload);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      _snack('✅ Personnalisation appliquée — le montant du frais a été '
          'personnalisé pour cet élève.');
    } else {
      _snack('❌ Erreur : ${r.error}', error: true);
    }
    await _reloadStructures();
  }

  Future<void> _openInstallments(_Fee fee) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _InstallmentsSheet(
        fee: fee,
        classDisplay: _classDisplay(fee),
        feeDisplayName: _feeDisplayName(fee),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // UI
  // ─────────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const Text(
            'Configuration des frais',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy900,
            ),
          ),
          const SizedBox(height: 10),

          // ── Barre d'actions (exact web : Nouveau frais / Copier année / Personnalisation) ──
          Row(
            children: <Widget>[
              Expanded(
                child: GradientButton(
                  label: 'Nouveau frais',
                  icon: Icons.add,
                  loading: _busy,
                  onPressed: _openNewFee,
                  height: 42,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _OutlineButton(
                  label: 'Copier année',
                  icon: Icons.copy,
                  onPressed: _openCopyYear,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _OutlineButton(
            label: 'Personnalisation',
            icon: Icons.manage_accounts,
            onPressed: _openOverride,
          ),
          const SizedBox(height: 12),

          // ── Filtres Niveau / Classe / Type ──
          _filtersCard(),
          const SizedBox(height: 10),

          // ── Barre de sélection multiple ──
          if (_selectedIds.isNotEmpty) ...<Widget>[
            _selectionBar(),
            const SizedBox(height: 10),
          ],

          // ── Contenu ──
          if (_error != null && !_loading) ...<Widget>[
            ErrorPanel(message: _error!, onRetry: _load),
          ] else if (_loading) ...<Widget>[
            for (int i = 0; i < 5; i++)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: ShimmerBox(width: double.infinity, height: 96, radius: 14),
              ),
          ] else if (_fees.isEmpty) ...<Widget>[
            HelmCard(
              child: Column(
                children: <Widget>[
                  Icon(Icons.add_circle_outline, size: 40, color: Colors.grey.shade300),
                  const SizedBox(height: 10),
                  const Text(
                    'Aucun frais configuré.',
                    style: TextStyle(fontSize: 13.5, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(height: 14),
                  GradientButton(
                    label: 'Configurer un frais',
                    icon: Icons.add,
                    onPressed: _openNewFee,
                    height: 42,
                  ),
                ],
              ),
            ),
          ] else ...<Widget>[
            ..._feeCards(),
          ],
        ],
      ),
    );
  }

  Widget _filtersCard() {
    final List<_Cls> classOptions = _filteredSortedClasses;
    // Le filtre classe doit rester cohérent avec la liste filtrée (effet web).
    final bool classValid =
        _filterClassId.isEmpty || classOptions.any((_Cls c) => c.id == _filterClassId);
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: <Widget>[
          _FilterDropdown(
            label: 'Niveau',
            value: _filterLevelId,
            hint: 'Tous les niveaux',
            items: _levels
                .map((_Level l) => MapEntry<String, String>(l.id, l.displayLabel))
                .toList(),
            onChanged: (String v) {
              setState(() {
                _filterLevelId = v;
                _filterClassId = '';
              });
              _reloadStructures();
            },
          ),
          const SizedBox(height: 10),
          _FilterDropdown(
            label: 'Classe',
            value: classValid ? _filterClassId : '',
            hint: 'Toutes les classes',
            items: classOptions
                .map((_Cls c) => MapEntry<String, String>(c.id, c.name))
                .toList(),
            onChanged: (String v) {
              setState(() => _filterClassId = v);
              _reloadStructures();
            },
          ),
          const SizedBox(height: 10),
          _FilterDropdown(
            label: 'Type',
            value: _filterFeeType,
            hint: 'Tous les types',
            items: _kFeeTypes
                .map((({String value, String label}) f) =>
                    MapEntry<String, String>(f.value, f.label))
                .toList(),
            onChanged: (String v) {
              setState(() => _filterFeeType = v);
              _reloadStructures();
            },
          ),
        ],
      ),
    );
  }

  Widget _selectionBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              '${_selectedIds.length} sélectionné(s)',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF92400E),
              ),
            ),
          ),
          TextButton(
            onPressed: () => setState(() => _selectedIds.clear()),
            child: const Text('Annuler', style: TextStyle(fontSize: 12)),
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: HelmPalette.crimson600,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            onPressed: _busy ? null : _bulkDelete,
            icon: const Icon(Icons.delete_outline, size: 15),
            label: Text('Supprimer (${_selectedIds.length})',
                style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  List<Widget> _feeCards() {
    final List<_Fee> list = _sortedStructures;
    final List<Widget> out = <Widget>[];
    for (int i = 0; i < list.length; i++) {
      final _Fee s = list[i];
      out.add(
        FadeSlideIn(
          delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
          child: _FeeCard(
            fee: s,
            selected: _selectedIds.contains(s.id),
            displayName: _feeDisplayName(s),
            typeLabel: _feeTypeLabel(s.feeType),
            classDisplay: _classDisplay(s),
            onToggle: () => setState(() {
              if (_selectedIds.contains(s.id)) {
                _selectedIds.remove(s.id);
              } else {
                _selectedIds.add(s.id);
              }
            }),
            onEdit: () => _openEditFee(s),
            onDelete: () => _delete(s),
            onInstallments: () => _openInstallments(s),
          ),
        ),
      );
      out.add(const SizedBox(height: 8));
    }
    return out;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte d'un frais (réplique compacte de la ligne du tableau web)
// ─────────────────────────────────────────────────────────────────────────────
class _FeeCard extends StatelessWidget {
  const _FeeCard({
    required this.fee,
    required this.selected,
    required this.displayName,
    required this.typeLabel,
    required this.classDisplay,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
    required this.onInstallments,
  });

  final _Fee fee;
  final bool selected;
  final String displayName;
  final String typeLabel;
  final String classDisplay;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onInstallments;

  @override
  Widget build(BuildContext context) {
    final bool hasInstallments = fee.isInstallment && fee.installments.isNotEmpty;
    final bool firstAtEnrollment = fee.installments
        .any((_Installment i) => i.dueDateType == 'AT_ENROLLMENT');
    final bool anyDaysAfter = fee.installments
        .any((_Installment i) => i.dueDateType == 'DAYS_AFTER_ENROLLMENT');

    return HelmCard(
      padding: const EdgeInsets.all(12),
      borderColor: selected ? HelmPalette.navy700.withValues(alpha: 0.35) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              GestureDetector(
                onTap: onToggle,
                child: Icon(
                  selected ? Icons.check_box : Icons.check_box_outline_blank,
                  size: 20,
                  color: selected ? HelmPalette.navy600 : Colors.grey.shade400,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  displayName,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                    height: 1.25,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              _IconAction(icon: Icons.edit_outlined, onTap: onEdit),
              _IconAction(
                icon: Icons.delete_outline,
                color: HelmPalette.crimson500,
                onTap: onDelete,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _Pill(
                label: typeLabel,
                fg: HelmPalette.graphite700,
                bg: const Color(0xFFF1F5F9),
                border: HelmPalette.borderLight,
              ),
              if (fee.levelId.isNotEmpty)
                _Pill(
                  label: fee.levelDisplay,
                  fg: HelmPalette.navy800,
                  bg: const Color(0xFFEFF6FF),
                  border: const Color(0xFFBFDBFE),
                )
              else
                _Pill(
                  label: 'Niveau : Tous',
                  fg: Colors.grey.shade500,
                  bg: const Color(0xFFF8FAFC),
                  border: HelmPalette.borderLight,
                ),
              if (fee.classId.isNotEmpty || fee.academicClassId.isNotEmpty)
                _Pill(
                  label: 'Classe : $classDisplay',
                  fg: HelmPalette.navy800,
                  bg: const Color(0xFFEFF6FF),
                  border: const Color(0xFFBFDBFE),
                ),
              _Pill(
                label: fee.isMandatory ? 'Obligatoire' : 'Facultatif',
                fg: fee.isMandatory ? Colors.white : HelmPalette.graphite700,
                bg: fee.isMandatory ? HelmPalette.navy800 : const Color(0xFFF1F5F9),
                border: fee.isMandatory ? HelmPalette.navy800 : HelmPalette.borderLight,
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: Text(
                  _fmtMoney(fee.totalAmount),
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              if (hasInstallments)
                GestureDetector(
                  onTap: onInstallments,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '${fee.installments.length} tranche(s)',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy700,
                          ),
                        ),
                        const Icon(Icons.expand_more,
                            size: 13, color: HelmPalette.navy700),
                      ],
                    ),
                  ),
                )
              else
                Text(
                  'Pas de tranches',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade400,
                  ),
                ),
            ],
          ),
          if (hasInstallments && (firstAtEnrollment || anyDaysAfter)) ...<Widget>[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: <Widget>[
                if (firstAtEnrollment)
                  _MiniTag(
                    label: '1ère = inscr.',
                    color: const Color(0xFF047857),
                    bg: const Color(0xFFECFDF5),
                    border: const Color(0xFFA7F3D0),
                  ),
                if (anyDaysAfter)
                  _MiniTag(
                    label: 'Jours après inscr.',
                    color: const Color(0xFFB45309),
                    bg: const Color(0xFFFFFBEB),
                    border: const Color(0xFFFDE68A),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.fg, required this.bg, required this.border});

  final String label;
  final Color fg;
  final Color bg;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({
    required this.label,
    required this.color,
    required this.bg,
    required this.border,
  });

  final String label;
  final Color color;
  final Color bg;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({required this.icon, required this.onTap, this.color});

  final IconData icon;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Icon(icon, size: 18, color: color ?? HelmPalette.graphite500),
      ),
    );
  }
}

/// Bouton secondaire bordure (équivalent `Button variant="outline"` web).
class _OutlineButton extends StatelessWidget {
  const _OutlineButton({required this.label, required this.onPressed, this.icon});

  final String label;
  final VoidCallback onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.25)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (icon != null) ...<Widget>[
                  Icon(icon, size: 16, color: HelmPalette.navySite),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.navySite,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Sélecteur compact label + dropdown (filtres Niveau / Classe / Type).
class _FilterDropdown extends StatelessWidget {
  const _FilterDropdown({
    required this.label,
    required this.value,
    required this.hint,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final String value;
  final String hint;
  final List<MapEntry<String, String>> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        SizedBox(
          width: 62,
          child: Text(
            label.toUpperCase(),
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: Colors.grey.shade600,
            ),
          ),
        ),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: value.isEmpty ? null : value,
                isExpanded: true,
                icon: const Icon(Icons.expand_more, size: 18, color: HelmPalette.graphite500),
                hint: Text(
                  hint,
                  style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite700),
                ),
                dropdownColor: Colors.white,
                borderRadius: BorderRadius.circular(12),
                items: <DropdownMenuItem<String>>[
                  DropdownMenuItem<String>(
                    value: '',
                    child: Text(hint, style: const TextStyle(fontSize: 12.5)),
                  ),
                  ...items.map((MapEntry<String, String> e) => DropdownMenuItem<String>(
                        value: e.key,
                        child: Text(e.value,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5)),
                      )),
                ],
                onChanged: (String? v) => onChanged(v ?? ''),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom sheet « Nouveau frais / Modifier le frais » (FeeStructureModal)
// ─────────────────────────────────────────────────────────────────────────────
class _InstallmentDraft {
  TextEditingController label;
  TextEditingController amount;
  String dueDate; // yyyy-MM-dd (mode FIXED)
  String dueDateType; // FIXED | AT_ENROLLMENT | DAYS_AFTER_ENROLLMENT
  TextEditingController daysOffset;
  int orderIndex;

  _InstallmentDraft({
    required this.label,
    required this.amount,
    required this.dueDate,
    required this.dueDateType,
    required this.daysOffset,
    required this.orderIndex,
  });

  void dispose() {
    label.dispose();
    amount.dispose();
    daysOffset.dispose();
  }
}

class _FeeFormSheet extends StatefulWidget {
  const _FeeFormSheet({
    required this.academicYearId,
    required this.levels,
    required this.classes,
    required this.isEdit,
    this.initial,
  });

  final String academicYearId;
  final List<_Level> levels;
  final List<_Cls> classes;
  final bool isEdit;
  final _Fee? initial;

  @override
  State<_FeeFormSheet> createState() => _FeeFormSheetState();
}

class _FeeFormSheetState extends State<_FeeFormSheet> {
  late final TextEditingController _nameCtrl =
      TextEditingController(text: widget.initial?.name ?? '');
  bool _nameManuallyEdited = false;
  late String _feeType = widget.initial?.feeType ?? 'TUITION';
  late final TextEditingController _customTypeCtrl =
      TextEditingController(text: widget.initial?.customFeeTypeLabel ?? '');
  late final TextEditingController _amountCtrl = TextEditingController(
      text: widget.initial == null ? '' : _amountToText(widget.initial!.totalAmount));
  late bool _isInstallment = widget.initial?.isInstallment ?? false;
  late bool _isMandatory = widget.initial?.isMandatory ?? true;
  late String _applyTo = _initialClassId.isNotEmpty ? 'class' : 'level';
  late String _levelId = _initialLevelId;
  late final Set<String> _classIds = <String>{if (_initialClassId.isNotEmpty) _initialClassId};
  late final List<_InstallmentDraft> _installments = _initialInstallments();
  String? _error;

  static String _amountToText(num v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  String get _initialClassId {
    final _Fee? f = widget.initial;
    if (f == null) return '';
    return f.academicClassId.isNotEmpty ? f.academicClassId : f.classId;
  }

  String get _initialLevelId {
    final _Fee? f = widget.initial;
    if (f == null) return '';
    // fee.levelId = school_levels UUID → retrouver l'edu id du sélecteur.
    for (final _Level l in widget.levels) {
      if (l.schoolLevelId == f.levelId) return l.id;
    }
    return f.levelId;
  }

  List<_InstallmentDraft> _initialInstallments() {
    final _Fee? f = widget.initial;
    if (f != null && f.installments.isNotEmpty) {
      final List<_Installment> sorted = List<_Installment>.from(f.installments)
        ..sort((_Installment a, _Installment b) =>
            (a.orderIndex ?? 0).compareTo(b.orderIndex ?? 0));
      return sorted.map((_Installment i) {
        return _InstallmentDraft(
          label: TextEditingController(text: i.label),
          amount: TextEditingController(text: _amountToText(i.amount)),
          dueDate: _isoDay(i.dueDate),
          dueDateType: i.dueDateType.isEmpty ? 'FIXED' : i.dueDateType,
          daysOffset:
              TextEditingController(text: i.daysOffset == null ? '' : '${i.daysOffset}'),
          orderIndex: i.orderIndex ?? 0,
        );
      }).toList();
    }
    // Par défaut : 1ère tranche à l'inscription (règle métier écoles privées).
    return <_InstallmentDraft>[
      _InstallmentDraft(
        label: TextEditingController(text: 'Tranche 1'),
        amount: TextEditingController(),
        dueDate: '',
        dueDateType: 'AT_ENROLLMENT',
        daysOffset: TextEditingController(),
        orderIndex: 0,
      ),
    ];
  }

  String _isoDay(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return '';
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _customTypeCtrl.dispose();
    _amountCtrl.dispose();
    for (final _InstallmentDraft i in _installments) {
      i.dispose();
    }
    super.dispose();
  }

  // ── Classes filtrées par le niveau choisi (logique web : par nom/code) ──
  List<_Cls> get _modalFilteredClasses {
    final List<_Cls> sorted = List<_Cls>.from(widget.classes)
      ..sort((_Cls a, _Cls b) => _classOrder(a.name).compareTo(_classOrder(b.name)));
    if (_levelId.isEmpty) return sorted;
    _Level? selected;
    for (final _Level l in widget.levels) {
      if (l.id == _levelId) selected = l;
    }
    if (selected == null) return sorted;
    final String levelCode = selected.code.toLowerCase();
    final String levelLabel = selected.label.toLowerCase();
    return sorted.where((_Cls c) {
      final String levelName = c.levelName.toLowerCase();
      final String classLevelCode = c.levelCode.toLowerCase();
      return levelName == levelCode ||
          levelName == levelLabel ||
          classLevelCode == levelCode ||
          classLevelCode == levelLabel ||
          (selected!.schoolLevelId.isNotEmpty &&
              c.schoolLevelId == selected.schoolLevelId);
    }).toList();
  }

  // ── Auto-génération du nom (comme le web) ──
  String get _autoName {
    String target = '';
    if (_applyTo == 'class' && _classIds.length == 1) {
      for (final _Cls c in widget.classes) {
        if (c.id == _classIds.first) target = c.name;
      }
    } else if (_applyTo == 'level' && _levelId.isNotEmpty) {
      for (final _Level l in widget.levels) {
        if (l.id == _levelId) target = l.displayLabel;
      }
    }
    final String prefix = _feeTypePrefix(_feeType, _customTypeCtrl.text);
    return target.isNotEmpty ? '$prefix — $target' : prefix;
  }

  num get _installmentsSum {
    num sum = 0;
    for (final _InstallmentDraft i in _installments) {
      sum += num.tryParse(i.amount.text.replaceAll(',', '.')) ?? 0;
    }
    return sum;
  }

  num get _totalAmountNum => num.tryParse(_amountCtrl.text.replaceAll(',', '.')) ?? 0;

  bool _isInstallmentValid(_InstallmentDraft i) {
    if (i.label.text.trim().isEmpty || i.amount.text.trim().isEmpty) return false;
    if (i.dueDateType == 'FIXED') return i.dueDate.isNotEmpty;
    if (i.dueDateType == 'DAYS_AFTER_ENROLLMENT') {
      final int? days = int.tryParse(i.daysOffset.text);
      return i.daysOffset.text.isNotEmpty && days != null && days >= 0;
    }
    return true; // AT_ENROLLMENT : toujours valide
  }

  bool get _installmentsValid =>
      !_isInstallment ||
      (_installments.every(_isInstallmentValid) &&
          (_installmentsSum - _totalAmountNum).abs() < 1);

  void _addInstallment() {
    setState(() {
      _installments.add(_InstallmentDraft(
        label: TextEditingController(text: 'Tranche ${_installments.length + 1}'),
        amount: TextEditingController(),
        dueDate: '',
        dueDateType: 'FIXED',
        daysOffset: TextEditingController(),
        orderIndex: _installments.length,
      ));
    });
  }

  void _removeInstallment(int idx) {
    setState(() {
      _installments[idx].dispose();
      _installments.removeAt(idx);
      for (int i = 0; i < _installments.length; i++) {
        _installments[i].orderIndex = i;
      }
    });
  }

  InputDecoration _decoration(String label, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: const TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
      hintStyle: const TextStyle(fontSize: 12, color: HelmPalette.graphite500),
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: HelmPalette.navy700, width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: HelmPalette.crimson500),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: HelmPalette.crimson500, width: 1.4),
      ),
    );
  }

  Future<void> _pickDueDate(_InstallmentDraft inst) async {
    final DateTime initial = DateTime.tryParse(inst.dueDate) ?? DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      builder: (BuildContext c, Widget? child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: Theme.of(c).colorScheme.copyWith(primary: HelmPalette.navySite)),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() {
        inst.dueDate =
            '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
      });
    }
  }

  void _submit() {
    final String name = _nameCtrl.text.trim();
    final num? amount = num.tryParse(_amountCtrl.text.replaceAll(',', '.'));
    if (name.isEmpty || amount == null || amount < 0) {
      setState(() => _error =
          'Le nom et un montant total valide sont obligatoires.');
      return;
    }
    if (_isInstallment && !_installmentsValid) {
      setState(() => _error = '⚠️ La somme doit être égale au montant total et chaque '
          'tranche doit avoir un libellé, un montant et une échéance valide.');
      return;
    }
    if (_feeType == 'OTHER' && _customTypeCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Précisez le type de frais.');
      return;
    }
    final List<Map<String, dynamic>> installments = _isInstallment
        ? _installments.map((_InstallmentDraft i) {
            return <String, dynamic>{
              'label': i.label.text.trim(),
              'amount': num.tryParse(i.amount.text.replaceAll(',', '.')) ?? 0,
              if (i.dueDateType == 'FIXED' && i.dueDate.isNotEmpty)
                'dueDate': DateTime.parse(i.dueDate).toIso8601String(),
              'dueDateType': i.dueDateType,
              if (i.dueDateType == 'DAYS_AFTER_ENROLLMENT' &&
                  int.tryParse(i.daysOffset.text) != null)
                'daysOffset': int.parse(i.daysOffset.text),
              'orderIndex': i.orderIndex,
            };
          }).toList()
        : const <Map<String, dynamic>>[];

    Navigator.of(context).pop(<String, dynamic>{
      'academicYearId': widget.academicYearId,
      'name': name,
      'feeType': _feeType,
      if (_feeType == 'OTHER' && _customTypeCtrl.text.trim().isNotEmpty)
        'customFeeTypeLabel': _customTypeCtrl.text.trim(),
      'totalAmount': amount,
      'isInstallment': _isInstallment,
      'isMandatory': _isMandatory,
      if (_levelId.isNotEmpty) 'levelId': _levelId,
      if (_applyTo == 'class' && _classIds.isNotEmpty)
        'classIds': _classIds.toList(),
      if (_isInstallment) 'installments': installments,
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<_Cls> classOptions = _modalFilteredClasses;
    final bool legacyType = _feeType == 'CANTEEN' || _feeType == 'OTHER';

    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      widget.isEdit ? 'Modifier le frais' : 'Nouveau frais',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () => Navigator.of(context).pop(),
                    child: const Icon(Icons.close, size: 20, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: HelmPalette.borderLight),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    // ── Type de frais ──
                      Text('Type de frais',
                          style: _kLabelStyle),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: HelmPalette.navySite.withValues(alpha: 0.15)),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _feeType,
                            isExpanded: true,
                            dropdownColor: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            icon: const Icon(Icons.expand_more,
                                size: 18, color: HelmPalette.graphite500),
                            items: <DropdownMenuItem<String>>[
                              ..._kFeeTypes.map((({String value, String label}) f) =>
                                  DropdownMenuItem<String>(
                                    value: f.value,
                                    child: Text(f.label,
                                        style: const TextStyle(fontSize: 13)),
                                  )),
                              if (widget.isEdit && legacyType)
                                DropdownMenuItem<String>(
                                  enabled: false,
                                  value: _feeType,
                                  child: Text(
                                    _feeType == 'CANTEEN'
                                        ? 'Cantine (obsolète)'
                                        : 'Autre (obsolète)',
                                    style: TextStyle(
                                        fontSize: 13, color: Colors.grey.shade400),
                                  ),
                                ),
                            ],
                            onChanged: (String? v) {
                              if (v == null) return;
                              setState(() {
                                _feeType = v;
                                _nameManuallyEdited = false;
                                _nameCtrl.text = _autoName;
                              });
                            },
                          ),
                        ),
                      ),
                      if (_feeType == 'GENERAL') ...<Widget>[
                        const SizedBox(height: 8),
                        _NoteBox(
                          bg: const Color(0xFFEEF2FF),
                          border: const Color(0xFFC7D2FE),
                          color: const Color(0xFF3730A3),
                          text: '💡 Frais généraux : frais transversal de l\u2019école '
                              '(tenue scolaire, carte ID, activités…). Il sera suivi '
                              'séparément dans l\u2019onglet « Frais généraux » du module '
                              'Finance. Sans niveau ni classe sélectionnés, il '
                              's\u2019applique à tous les élèves de l\u2019école.',
                        ),
                      ],
                      if (_feeType == 'EXAMEN') ...<Widget>[
                        const SizedBox(height: 8),
                        _NoteBox(
                          bg: const Color(0xFFFFFBEB),
                          border: const Color(0xFFFDE68A),
                          color: const Color(0xFF92400E),
                          text: '💡 Frais d\u2019examen : réservé aux classes à examen '
                              'national — CM2 (CEP), 3ème (BEPC), Terminale '
                              '(Baccalauréat), CAP. Choisissez « Classe spécifique » '
                              'puis les classes concernées. Il sera suivi dans '
                              'l\u2019onglet « Frais des examens ».',
                        ),
                      ],
                      const SizedBox(height: 14),

                      // ── Appliquer à ──
                      Text('Appliquer à', style: _kLabelStyle),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _RadioRow(
                              label: 'Niveau',
                              groupValue: _applyTo,
                              value: 'level',
                              onChanged: (String v) => setState(() => _applyTo = v),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _RadioRow(
                              label: 'Classe spécifique',
                              groupValue: _applyTo,
                              value: 'class',
                              onChanged: (String v) => setState(() => _applyTo = v),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // ── Niveau ──
                      Text(
                        _applyTo == 'class'
                            ? 'Niveau (filtre les classes)'
                            : 'Niveau',
                        style: _kLabelStyle,
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: HelmPalette.navySite.withValues(alpha: 0.15)),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _levelId.isEmpty ? null : _levelId,
                            isExpanded: true,
                            hint: const Text('Sélectionner un niveau',
                                style: TextStyle(fontSize: 13)),
                            dropdownColor: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            icon: const Icon(Icons.expand_more,
                                size: 18, color: HelmPalette.graphite500),
                            items: widget.levels
                                .map((_Level l) => DropdownMenuItem<String>(
                                      value: l.id,
                                      child: Text(l.displayLabel,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 13)),
                                    ))
                                .toList(),
                            onChanged: (String? v) {
                              setState(() {
                                _levelId = v ?? '';
                                _classIds.clear();
                                _nameManuallyEdited = false;
                                _nameCtrl.text = _autoName;
                              });
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // ── Classes (sélection multiple) ──
                      if (_applyTo == 'class') ...<Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                'Classes (${_classIds.length} sélectionnée${_classIds.length > 1 ? 's' : ''})',
                                style: _kLabelStyle,
                              ),
                            ),
                            if (classOptions.isNotEmpty) ...<Widget>[
                              GestureDetector(
                                onTap: () => setState(() {
                                  _classIds
                                    ..clear()
                                    ..addAll(classOptions.map((_Cls c) => c.id));
                                }),
                                child: const Text(
                                  'Tout sélectionner',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.navy600,
                                  ),
                                ),
                              ),
                              const Text('  |  ',
                                  style: TextStyle(fontSize: 11, color: Color(0xFFCBD5E1))),
                              GestureDetector(
                                onTap: () => setState(() => _classIds.clear()),
                                child: const Text(
                                  'Tout désélectionner',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.graphite500,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (_levelId.isEmpty)
                          _NoteBox(
                            bg: const Color(0xFFF8FAFC),
                            border: HelmPalette.borderLight,
                            color: HelmPalette.graphite500,
                            text: 'Sélectionnez d\u2019abord un niveau pour voir les classes.',
                            italic: true,
                          )
                        else if (classOptions.isEmpty)
                          _NoteBox(
                            bg: const Color(0xFFF8FAFC),
                            border: HelmPalette.borderLight,
                            color: HelmPalette.graphite500,
                            text: 'Aucune classe pour ce niveau.',
                            italic: true,
                          )
                        else
                          Container(
                            constraints: const BoxConstraints(maxHeight: 180),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: HelmPalette.borderLight),
                            ),
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: classOptions.length,
                              itemBuilder: (BuildContext c, int i) {
                                final _Cls cls = classOptions[i];
                                final bool checked = _classIds.contains(cls.id);
                                return InkWell(
                                  onTap: () => setState(() {
                                    if (checked) {
                                      _classIds.remove(cls.id);
                                    } else {
                                      _classIds.add(cls.id);
                                    }
                                    _nameManuallyEdited = false;
                                    _nameCtrl.text = _autoName;
                                  }),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: checked
                                          ? const Color(0xFFEFF6FF)
                                          : Colors.white,
                                      border: Border(
                                        bottom: BorderSide(
                                            color: i == classOptions.length - 1
                                                ? Colors.transparent
                                                : HelmPalette.borderLight),
                                      ),
                                    ),
                                    child: Row(
                                      children: <Widget>[
                                        Icon(
                                          checked
                                              ? Icons.check_box
                                              : Icons.check_box_outline_blank,
                                          size: 17,
                                          color: checked
                                              ? HelmPalette.navy600
                                              : Colors.grey.shade400,
                                        ),
                                        const SizedBox(width: 9),
                                        Expanded(
                                          child: Text(cls.name,
                                              style: const TextStyle(fontSize: 12.5)),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        if (_classIds.length > 1) ...<Widget>[
                          const SizedBox(height: 8),
                          _NoteBox(
                            bg: const Color(0xFFEFF6FF),
                            border: const Color(0xFFBFDBFE),
                            color: HelmPalette.navy800,
                            text: '💡 Création groupée : ${_classIds.length} frais '
                                'identiques seront créés (un par classe sélectionnée). '
                                'Chaque classe apparaîtra individuellement dans le tableau.',
                          ),
                        ],
                        const SizedBox(height: 14),
                      ],

                      // ── Nom du frais ──
                      Text('Nom du frais', style: _kLabelStyle),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _nameCtrl,
                        decoration: _decoration('Nom du frais',
                            hint: 'Auto-généré'),
                        onChanged: (_) => setState(() => _nameManuallyEdited = true),
                      ),
                      if (!_nameManuallyEdited) ...<Widget>[
                        const SizedBox(height: 4),
                        const Text(
                          '💡 Le nom se remplit automatiquement.',
                          style: TextStyle(fontSize: 10.5, color: HelmPalette.navy600),
                        ),
                      ],
                      const SizedBox(height: 14),

                      // ── Montant total ──
                      Text('Montant total (XOF)', style: _kLabelStyle),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _amountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(),
                        decoration: _decoration('Montant total', hint: '0'),
                      ),
                      const SizedBox(height: 12),

                      // ── Toggles ──
                      _CheckRow(
                        label: 'Paiement en tranches',
                        value: _isInstallment,
                        onChanged: (bool v) => setState(() => _isInstallment = v),
                      ),
                      _CheckRow(
                        label: 'Frais obligatoire',
                        value: _isMandatory,
                        onChanged: (bool v) => setState(() => _isMandatory = v),
                      ),

                      // ── Tranches ──
                      if (_isInstallment) ...<Widget>[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: HelmPalette.borderLight),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Text(
                                'Tranches',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.navy900,
                                ),
                              ),
                              const SizedBox(height: 6),
                              _NoteBox(
                                bg: const Color(0xFFEFF6FF),
                                border: const Color(0xFFBFDBFE),
                                color: HelmPalette.navy800,
                                text: '💡 Tranche 1 = À l\u2019inscription par défaut '
                                    '(règle usuelle des écoles privées). Pour les '
                                    'tranches suivantes : date fixe, à l\u2019inscription, '
                                    'ou X jours après inscription.',
                              ),
                              const SizedBox(height: 10),
                              ..._installments
                                  .asMap()
                                  .entries
                                  .map((MapEntry<int, _InstallmentDraft> e) =>
                                      _installmentEditor(e.key, e.value)),
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: _OutlineButton(
                                  label: 'Ajouter une tranche',
                                  icon: Icons.add,
                                  onPressed: _addInstallment,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: <Widget>[
                                  const Text('Somme :',
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          color: HelmPalette.graphite700)),
                                  const Spacer(),
                                  Text(
                                    '${_kNum.format(_installmentsSum)} / ${_kNum.format(_totalAmountNum)} XOF',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: (_installmentsSum - _totalAmountNum).abs() < 1
                                          ? const Color(0xFF059669)
                                          : const Color(0xFFE11D48),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],

                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 10),
                        Text(
                          _error!,
                          style: const TextStyle(
                              fontSize: 11.5, color: HelmPalette.crimson600),
                        ),
                      ],
                    const SizedBox(height: 16),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _OutlineButton(
                            label: 'Annuler',
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: GradientButton(
                            label: _submitLabel,
                            icon: Icons.check,
                            onPressed: _submit,
                            height: 42,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String get _submitLabel {
    if (widget.isEdit) return 'Enregistrer';
    if (_applyTo == 'class' && _classIds.length > 1) {
      return 'Créer ${_classIds.length} frais';
    }
    return 'Créer';
  }

  Widget _installmentEditor(int idx, _InstallmentDraft inst) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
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
                child: TextFormField(
                  controller: inst.label,
                  decoration: _decoration('Libellé'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: inst.amount,
                  keyboardType: const TextInputType.numberWithOptions(),
                  decoration: _decoration('Montant'),
                ),
              ),
              if (_installments.length > 1) ...<Widget>[
                const SizedBox(width: 6),
                _IconAction(
                  icon: Icons.delete_outline,
                  color: const Color(0xFFE11D48),
                  onTap: () => _removeInstallment(idx),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: inst.dueDateType,
                isExpanded: true,
                dropdownColor: Colors.white,
                borderRadius: BorderRadius.circular(12),
                icon: const Icon(Icons.expand_more, size: 18, color: HelmPalette.graphite500),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem<String>(
                      value: 'AT_ENROLLMENT',
                      child: Text('À l\u2019inscription', style: TextStyle(fontSize: 12.5))),
                  DropdownMenuItem<String>(
                      value: 'DAYS_AFTER_ENROLLMENT',
                      child: Text('Jours après inscription', style: TextStyle(fontSize: 12.5))),
                  DropdownMenuItem<String>(
                      value: 'FIXED',
                      child: Text('Date fixe', style: TextStyle(fontSize: 12.5))),
                ],
                onChanged: (String? v) =>
                    setState(() => inst.dueDateType = v ?? 'FIXED'),
              ),
            ),
          ),
          if (inst.dueDateType == 'FIXED') ...<Widget>[
            const SizedBox(height: 8),
            InkWell(
              onTap: () => _pickDueDate(inst),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border:
                      Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
                ),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.calendar_today, size: 15, color: HelmPalette.graphite500),
                    const SizedBox(width: 8),
                    Text(
                      inst.dueDate.isEmpty
                          ? 'Date d\u2019échéance'
                          : _formatIsoDay(inst.dueDate),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: inst.dueDate.isEmpty
                            ? HelmPalette.graphite500
                            : HelmPalette.graphite700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (inst.dueDateType == 'AT_ENROLLMENT') ...<Widget>[
            const SizedBox(height: 8),
            _NoteBox(
              bg: const Color(0xFFECFDF5),
              border: const Color(0xFFA7F3D0),
              color: const Color(0xFF047857),
              text: '✅ L\u2019échéance sera calculée = date d\u2019inscription de '
                  'l\u2019élève. Aucune date à saisir ici.',
            ),
          ],
          if (inst.dueDateType == 'DAYS_AFTER_ENROLLMENT') ...<Widget>[
            const SizedBox(height: 8),
            TextFormField(
              controller: inst.daysOffset,
              keyboardType: const TextInputType.numberWithOptions(),
              decoration: _decoration('Nombre de jours après l\u2019inscription',
                  hint: 'Ex: 30 = 30 jours après l\u2019inscription'),
            ),
          ],
        ],
      ),
    );
  }

  String _formatIsoDay(String iso) {
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return iso;
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}

const TextStyle _kLabelStyle = TextStyle(
  fontSize: 10.5,
  fontWeight: FontWeight.w700,
  letterSpacing: 0.4,
  color: HelmPalette.graphite700,
);

class _NoteBox extends StatelessWidget {
  const _NoteBox({
    required this.bg,
    required this.border,
    required this.color,
    required this.text,
    this.italic = false,
  });

  final Color bg;
  final Color border;
  final Color color;
  final String text;
  final bool italic;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.8,
          height: 1.4,
          color: color,
          fontStyle: italic ? FontStyle.italic : FontStyle.normal,
        ),
      ),
    );
  }
}

class _RadioRow extends StatelessWidget {
  const _RadioRow({
    required this.label,
    required this.groupValue,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String groupValue;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final bool active = groupValue == value;
    return InkWell(
      onTap: () => onChanged(value),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? const Color(0xFF93C5FD) : HelmPalette.borderLight,
          ),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              active ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 17,
              color: active ? HelmPalette.navy600 : Colors.grey.shade400,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? HelmPalette.navy800 : HelmPalette.graphite700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              value ? Icons.check_box : Icons.check_box_outline_blank,
              size: 19,
              color: value ? const Color(0xFF4F46E5) : Colors.grey.shade400,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom sheet « Copier vers nouvelle année »
// ─────────────────────────────────────────────────────────────────────────────
class _CopyYearSheet extends StatefulWidget {
  const _CopyYearSheet({required this.years});

  final List<_YearOpt> years;

  @override
  State<_CopyYearSheet> createState() => _CopyYearSheetState();
}

class _CopyYearSheetState extends State<_CopyYearSheet> {
  String _from = '';
  String _to = '';

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'Copier vers nouvelle année',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
              ),
              InkWell(
                onTap: () => Navigator.of(context).pop(),
                child: const Icon(Icons.close, size: 20, color: HelmPalette.graphite500),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text('Année source', style: _kLabelStyle),
          const SizedBox(height: 6),
          _yearSelector(_from, (String v) => setState(() => _from = v)),
          const SizedBox(height: 12),
          Text('Année cible', style: _kLabelStyle),
          const SizedBox(height: 6),
          _yearSelector(_to, (String v) => setState(() => _to = v)),
          const SizedBox(height: 18),
          Row(
            children: <Widget>[
              Expanded(
                child: _OutlineButton(
                  label: 'Annuler',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GradientButton(
                  label: 'Copier',
                  icon: Icons.copy,
                  onPressed: (_from.isEmpty || _to.isEmpty || _from == _to)
                      ? null
                      : () => Navigator.of(context)
                          .pop((from: _from, to: _to)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _yearSelector(String value, ValueChanged<String> onChanged) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value.isEmpty ? null : value,
          isExpanded: true,
          hint: const Text('— Choisir —', style: TextStyle(fontSize: 13)),
          dropdownColor: Colors.white,
          borderRadius: BorderRadius.circular(12),
          icon: const Icon(Icons.expand_more, size: 18, color: HelmPalette.graphite500),
          items: widget.years
              .map((_YearOpt y) => DropdownMenuItem<String>(
                    value: y.id,
                    child: Text(y.name, style: const TextStyle(fontSize: 13)),
                  ))
              .toList(),
          onChanged: (String? v) => onChanged(v ?? ''),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom sheet « Personnalisation élève » (FeeOverrideModal)
// ─────────────────────────────────────────────────────────────────────────────
class _OverrideSheet extends StatefulWidget {
  const _OverrideSheet({
    required this.academicYearId,
    required this.repository,
    required this.structures,
    required this.levels,
    required this.classes,
    required this.feeDisplayName,
  });

  final String academicYearId;
  final _FeesRepository repository;
  final List<_Fee> structures;
  final List<_Level> levels;
  final List<_Cls> classes;
  final String Function(_Fee) feeDisplayName;

  @override
  State<_OverrideSheet> createState() => _OverrideSheetState();
}

class _OverrideSheetState extends State<_OverrideSheet> {
  String _levelId = '';
  String _classId = '';
  String _studentId = '';
  String _feeStructureId = '';
  final TextEditingController _percentCtrl = TextEditingController();
  final TextEditingController _reductionCtrl = TextEditingController();
  final TextEditingController _customCtrl = TextEditingController();
  final TextEditingController _reasonCtrl = TextEditingController();

  List<_StudentAcc> _students = const <_StudentAcc>[];
  bool _loadingStudents = false;
  String? _error;

  @override
  void dispose() {
    _percentCtrl.dispose();
    _reductionCtrl.dispose();
    _customCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  List<_Cls> get _filteredClasses {
    if (_levelId.isEmpty) return widget.classes;
    _Level? selected;
    for (final _Level l in widget.levels) {
      if (l.id == _levelId) selected = l;
    }
    if (selected == null) return widget.classes;
    return widget.classes.where((_Cls c) {
      return (selected!.schoolLevelId.isNotEmpty &&
              c.schoolLevelId == selected.schoolLevelId) ||
          c.levelCode == selected.code ||
          c.levelName == selected.code ||
          c.levelName == selected.label;
    }).toList();
  }

  List<_Fee> get _sortedFees {
    // Exact web : `sortedStructures.filter((f) => f.isActive)` puis tri classe→nom.
    final List<_Fee> list = List<_Fee>.from(
      widget.structures.where((_Fee f) => f.isActive),
    )
      ..sort((_Fee a, _Fee b) {
        final String clsA = a.academicClassName.isNotEmpty
            ? a.academicClassName
            : a.className;
        final String clsB = b.academicClassName.isNotEmpty
            ? b.academicClassName
            : b.className;
        if (clsA != clsB) return clsA.compareTo(clsB);
        return a.name.compareTo(b.name);
      });
    return list;
  }

  _Fee? get _selectedFee {
    for (final _Fee f in _sortedFees) {
      if (f.id == _feeStructureId) return f;
    }
    return null;
  }

  num get _originalAmount => _selectedFee?.totalAmount ?? 0;

  // Élèves triés par nom (web studentsByLastName) + filtre niveau hors classe.
  List<_StudentAcc> get _filteredStudents {
    List<_StudentAcc> result = List<_StudentAcc>.from(_students);
    if (_levelId.isNotEmpty && _classId.isEmpty) {
      final Set<String> levelClassIds = <String>{
        for (final _Cls c in _filteredClasses) c.id,
      };
      result = result
          .where((_StudentAcc a) =>
              a.enrollmentClassIds.any(levelClassIds.contains))
          .toList();
    }
    return result..sort((_StudentAcc a, _StudentAcc b) =>
        a.lastName.toLowerCase().compareTo(b.lastName.toLowerCase()));
  }

  Future<void> _loadStudents() async {
    if (widget.academicYearId.isEmpty) {
      setState(() => _students = const <_StudentAcc>[]);
      return;
    }
    setState(() => _loadingStudents = true);
    final List<_StudentAcc> list = await widget.repository.studentAccounts(
      widget.academicYearId,
      classId: _classId.isEmpty ? null : _classId,
    );
    if (!mounted) return;
    setState(() {
      _students = list;
      _loadingStudents = false;
    });
  }

  void _onFeeChanged(String id) {
    setState(() {
      _feeStructureId = id;
      _percentCtrl.clear();
      _reductionCtrl.clear();
      _customCtrl.clear();
    });
  }

  // Handlers réduction — calculs identiques au web.
  void _onPercentChanged(String v) {
    setState(() {
      _percentCtrl.text = v;
      if (_originalAmount <= 0) return;
      final double? pct = double.tryParse(v.replaceAll(',', '.'));
      if (pct == null || pct < 0 || pct > 100) {
        _reductionCtrl.clear();
        _customCtrl.text = _originalAmount.toStringAsFixed(0);
        return;
      }
      final double reduction = _originalAmount * pct / 100;
      _reductionCtrl.text = reduction.toStringAsFixed(0);
      _customCtrl.text =
          (_originalAmount - reduction).clamp(0, double.infinity).toStringAsFixed(0);
    });
  }

  void _onReductionChanged(String v) {
    setState(() {
      _reductionCtrl.text = v;
      _percentCtrl.clear();
      if (_originalAmount <= 0) return;
      final double? amt = double.tryParse(v.replaceAll(',', '.'));
      if (amt == null || amt < 0) {
        _customCtrl.text = _originalAmount.toStringAsFixed(0);
        return;
      }
      _customCtrl.text =
          (_originalAmount - amt).clamp(0, double.infinity).toStringAsFixed(0);
    });
  }

  InputDecoration _decoration(String label, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: const TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
      hintStyle: const TextStyle(fontSize: 12, color: HelmPalette.graphite500),
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: HelmPalette.navy700, width: 1.4),
      ),
    );
  }

  Widget _selector({
    required String hint,
    required String value,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value.isEmpty ? null : value,
          isExpanded: true,
          hint: Text(hint, style: const TextStyle(fontSize: 12.5)),
          dropdownColor: Colors.white,
          borderRadius: BorderRadius.circular(12),
          icon: const Icon(Icons.expand_more, size: 18, color: HelmPalette.graphite500),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }

  void _submit() {
    final num? amount = num.tryParse(_customCtrl.text.replaceAll(',', '.'));
    final String reason = _reasonCtrl.text.trim();
    if (_studentId.isEmpty ||
        _feeStructureId.isEmpty ||
        amount == null ||
        reason.isEmpty) {
      setState(() => _error =
          'Élève, frais concerné, montant personnalisé et motif sont obligatoires.');
      return;
    }
    setState(() => _error = null);
    Navigator.of(context).pop(<String, dynamic>{
      'studentId': _studentId,
      'feeStructureId': _feeStructureId,
      'customAmount': amount,
      'reason': reason,
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<_StudentAcc> studentOptions = _filteredStudents;
    _StudentAcc? selectedStudent;
    for (final _StudentAcc a in studentOptions) {
      if (a.studentId == _studentId) selectedStudent = a;
    }

    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
              child: Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      'Personnalisation élève',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () => Navigator.of(context).pop(),
                    child: const Icon(Icons.close, size: 20, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: HelmPalette.borderLight),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    // ── Cascade niveau → classe (comme le web) ──
                    Text('Niveau scolaire', style: _kLabelStyle),
                    const SizedBox(height: 6),
                    _selector(
                      hint: 'Tous les niveaux',
                      value: _levelId,
                      items: widget.levels
                          .map((_Level l) => DropdownMenuItem<String>(
                                value: l.id,
                                child: Text(l.displayLabel,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5)),
                              ))
                            .toList(),
                        onChanged: (String? v) {
                          setState(() {
                            _levelId = v ?? '';
                            _classId = '';
                            _studentId = '';
                          });
                          _loadStudents();
                        },
                      ),
                      const SizedBox(height: 12),
                      Text('Classe', style: _kLabelStyle),
                      const SizedBox(height: 6),
                      _selector(
                        hint: 'Toutes les classes',
                        value: _classId,
                        items: _filteredClasses
                            .map((_Cls c) => DropdownMenuItem<String>(
                                  value: c.id,
                                  child: Text(c.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12.5)),
                                ))
                            .toList(),
                        onChanged: (String? v) {
                          setState(() {
                            _classId = v ?? '';
                            _studentId = '';
                          });
                          _loadStudents();
                        },
                      ),
                      const SizedBox(height: 12),

                      // ── Élève ──
                      Text('Rechercher un élève', style: _kLabelStyle),
                      const SizedBox(height: 6),
                      if (_loadingStudents)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 10),
                          child: ShimmerBox(width: double.infinity, height: 44, radius: 12),
                        )
                      else if (_classId.isEmpty && _students.isEmpty)
                        _NoteBox(
                          bg: const Color(0xFFF8FAFC),
                          border: HelmPalette.borderLight,
                          color: HelmPalette.graphite500,
                          text: 'Sélectionnez une classe pour lister ses élèves, ou '
                              'choisissez un niveau puis cherchez parmi tous les élèves.',
                          italic: true,
                        )
                      else if (studentOptions.isEmpty)
                        _NoteBox(
                          bg: const Color(0xFFF8FAFC),
                          border: HelmPalette.borderLight,
                          color: HelmPalette.graphite500,
                          text: 'Aucun élève trouvé pour ce filtre.',
                          italic: true,
                        )
                      else
                        _selector(
                          hint: 'Sélectionner un élève',
                          value: _studentId,
                          items: studentOptions
                              .map((_StudentAcc a) => DropdownMenuItem<String>(
                                    value: a.studentId,
                                    child: Text(a.displayLabel,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12.5)),
                                  ))
                              .toList(),
                          onChanged: (String? v) {
                            setState(() {
                              _studentId = v ?? '';
                              if (selectedStudent != null && v != null) {
                                _customCtrl.clear();
                              }
                            });
                          },
                        ),
                      if (selectedStudent != null) ...<Widget>[
                        const SizedBox(height: 4),
                        Text(
                          'Matricule : ${selectedStudent.matricule.isEmpty ? '—' : selectedStudent.matricule}',
                          style: const TextStyle(
                              fontSize: 10.5, color: HelmPalette.graphite500),
                        ),
                      ],
                      const SizedBox(height: 12),

                      // ── Frais concerné ──
                      Text('Frais concerné', style: _kLabelStyle),
                      const SizedBox(height: 6),
                      _selector(
                        hint: 'Sélectionner un frais',
                        value: _feeStructureId,
                        items: _sortedFees
                            .map((_Fee f) => DropdownMenuItem<String>(
                                  value: f.id,
                                  child: Text(
                                    '${widget.feeDisplayName(f)} — ${_fmtMoney(f.totalAmount)}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                ))
                            .toList(),
                        onChanged: (String? v) => _onFeeChanged(v ?? ''),
                      ),
                      const SizedBox(height: 12),

                      // ── Réductions (montant original → réduction → final) ──
                      if (_originalAmount > 0) ...<Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text('Réduction (%)', style: _kLabelStyle),
                                  const SizedBox(height: 6),
                                  TextFormField(
                                    controller: _percentCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                            decimal: true),
                                    decoration:
                                        _decoration('Pourcentage', hint: '0'),
                                    onChanged: _onPercentChanged,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text('Réduction (XOF)', style: _kLabelStyle),
                                  const SizedBox(height: 6),
                                  TextFormField(
                                    controller: _reductionCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(),
                                    decoration:
                                        _decoration('Montant', hint: '0'),
                                    onChanged: _onReductionChanged,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      Text('Montant personnalisé (XOF)', style: _kLabelStyle),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _customCtrl,
                        keyboardType: const TextInputType.numberWithOptions(),
                        decoration: _decoration('Montant final',
                            hint: _originalAmount > 0
                                ? 'Original : ${_fmtMoney(_originalAmount)}'
                                : '0'),
                      ),
                      if (_originalAmount > 0 && _customCtrl.text.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Original : ${_fmtMoney(_originalAmount)}',
                            style: const TextStyle(
                                fontSize: 10.5, color: HelmPalette.graphite500),
                          ),
                        ),
                      const SizedBox(height: 12),

                      // ── Motif ──
                      Text('Motif', style: _kLabelStyle),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _reasonCtrl,
                        maxLines: 2,
                        decoration: _decoration('Motif de la personnalisation',
                            hint: 'Ex : bourse, remise famille, cas social…'),
                      ),

                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 10),
                        Text(
                          _error!,
                          style: const TextStyle(
                              fontSize: 11.5, color: HelmPalette.crimson600),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _OutlineButton(
                              label: 'Annuler',
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: GradientButton(
                              label: 'Appliquer',
                              icon: Icons.check,
                              onPressed: _submit,
                              height: 42,
                            ),
                          ),
                        ],
                      ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom sheet « Tranches de paiement » (popover hologramme web)
// ─────────────────────────────────────────────────────────────────────────────
class _InstallmentsSheet extends StatelessWidget {
  const _InstallmentsSheet({
    required this.fee,
    required this.classDisplay,
    required this.feeDisplayName,
  });

  final _Fee fee;
  final String classDisplay;
  final String feeDisplayName;

  String _dueDateTypeLabel(_Installment i) {
    final String t = i.dueDateType.isEmpty ? 'FIXED' : i.dueDateType;
    if (t == 'AT_ENROLLMENT') return 'À l\u2019inscription';
    if (t == 'DAYS_AFTER_ENROLLMENT') return '${i.daysOffset ?? 0} jour(s) après inscription';
    return 'Date fixe';
  }

  String _dueDateDescription(_Installment i) {
    final String t = i.dueDateType.isEmpty ? 'FIXED' : i.dueDateType;
    if (t == 'AT_ENROLLMENT') {
      return 'Sera calculée à l\u2019inscription de l\u2019élève';
    }
    if (t == 'DAYS_AFTER_ENROLLMENT') {
      return '${i.daysOffset ?? 0} jour(s) après l\u2019inscription';
    }
    if (i.dueDate.isNotEmpty) {
      final DateTime? d = DateTime.tryParse(i.dueDate);
      if (d != null) {
        return '${d.day.toString().padLeft(2, '0')} ${_kMonthsFr[d.month - 1]} ${d.year}';
      }
    }
    return '—';
  }

  IconData _dueDateIcon(_Installment i) {
    final String t = i.dueDateType.isEmpty ? 'FIXED' : i.dueDateType;
    if (t == 'AT_ENROLLMENT') return Icons.event_available;
    if (t == 'DAYS_AFTER_ENROLLMENT') return Icons.event_repeat;
    return Icons.schedule;
  }

  Color _dueDateIconColor(_Installment i) {
    final String t = i.dueDateType.isEmpty ? 'FIXED' : i.dueDateType;
    if (t == 'AT_ENROLLMENT') return const Color(0xFF059669);
    if (t == 'DAYS_AFTER_ENROLLMENT') return const Color(0xFFD97706);
    return const Color(0xFF64748B);
  }

  @override
  Widget build(BuildContext context) {
    final List<_Installment> sorted = List<_Installment>.from(fee.installments)
      ..sort((_Installment a, _Installment b) =>
          (a.orderIndex ?? 0).compareTo(b.orderIndex ?? 0));

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // ── Header dégradé (hologramme web) ──
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[
                  HelmPalette.navy600,
                  Color(0xFF4F46E5),
                  Color(0xFF9333EA),
                ],
              ),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
                  ),
                  child: const Icon(Icons.calendar_today, size: 19, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Tranches de paiement',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        '${sorted.length} tranche(s) · Total : ${_fmtMoney(fee.totalAmount)}',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () => Navigator.of(context).pop(),
                  child: Icon(Icons.close, size: 18, color: Colors.white.withValues(alpha: 0.9)),
                ),
              ],
            ),
          ),

          // ── Frais concerné ──
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: const Color(0xFFF8FAFC),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'FRAIS',
                  style: TextStyle(
                    fontSize: 9.5,
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w700,
                    color: Colors.grey.shade500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  feeDisplayName,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1E293B),
                  ),
                ),
                if (fee.classId.isNotEmpty || fee.academicClassId.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    'Classe : $classDisplay',
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF64748B)),
                  ),
                ],
              ],
            ),
          ),

          // ── Liste des tranches ──
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: sorted.length,
              itemBuilder: (BuildContext c, int i) {
                final _Installment inst = sorted[i];
                final String mode =
                    inst.dueDateType.isEmpty ? 'FIXED' : inst.dueDateType;
                final Color leftColor = mode == 'AT_ENROLLMENT'
                    ? const Color(0xFF10B981)
                    : mode == 'DAYS_AFTER_ENROLLMENT'
                        ? const Color(0xFFF59E0B)
                        : const Color(0xFF94A3B8);
                final Color rowBg = mode == 'AT_ENROLLMENT'
                    ? const Color(0xFFF0FDF4)
                    : mode == 'DAYS_AFTER_ENROLLMENT'
                        ? const Color(0xFFFFFBEB)
                        : const Color(0xFFF8FAFC);
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  decoration: BoxDecoration(
                    color: rowBg,
                    border: Border(
                      left: BorderSide(color: leftColor, width: 4),
                      bottom: BorderSide(
                        color: i == sorted.length - 1
                            ? Colors.transparent
                            : const Color(0xFFF1F5F9),
                      ),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            width: 26,
                            height: 26,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(color: const Color(0xFFCBD5E1)),
                            ),
                            child: Text(
                              '${i + 1}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF334155),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  inst.label,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF1E293B),
                                  ),
                                ),
                                Text(
                                  _dueDateTypeLabel(inst),
                                  style: const TextStyle(
                                      fontSize: 10.5, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            _fmtMoney(inst.amount),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Padding(
                        padding: const EdgeInsets.only(left: 36),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              _dueDateIcon(inst),
                              size: 12,
                              color: _dueDateIconColor(inst),
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                _dueDateDescription(inst),
                                style: const TextStyle(
                                    fontSize: 10.5, color: Color(0xFF475569)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),

          // ── Footer — somme de contrôle ──
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[Color(0xFFF8FAFC), Color(0xFFEFF6FF)],
              ),
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(20)),
            ),
            child: Row(
              children: <Widget>[
                const Text(
                  'Somme des tranches :',
                  style: TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
                ),
                const Spacer(),
                Text(
                  _fmtMoney(fee.totalAmount),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Mois courts français (rendu `toLocaleDateString('fr-FR')` du web).
const List<String> _kMonthsFr = <String>[
  'janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin',
  'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.',
];

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes endpoints NestJS que la web-app (sans /api)
// ═══════════════════════════════════════════════════════════════════════════
class _FeesRepository {
  _FeesRepository(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get dio {
    final Dio? d = _dio;
    if (d == null) {
      throw StateError('Dio non attaché au repository des frais');
    }
    return d;
  }

  // GET /finance/fee-structures?academicYearId[&levelId&classId&feeType]
  Future<List<_Fee>> feeStructures(
    String yearId, {
    String? levelId,
    String? classId,
    String? feeType,
  }) async {
    final dynamic data = await _getRaw(
      '/finance/fee-structures',
      query: <String, dynamic>{
        'academicYearId': yearId,
        'levelId': levelId,
        'classId': classId,
        'feeType': feeType,
      },
    );
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_Fee.fromJson)
        .toList();
  }

  // POST /finance/fee-structures
  Future<({bool ok, String error})> createFeeStructure(Map<String, dynamic> body) =>
      _mutate('/finance/fee-structures', method: 'POST', body: body);

  // PATCH /finance/fee-structures/{id}
  Future<({bool ok, String error})> updateFeeStructure(
          String id, Map<String, dynamic> body) =>
      _mutate('/finance/fee-structures/$id', method: 'PATCH', body: body);

  // DELETE /finance/fee-structures/{id}
  Future<({bool ok, String error})> deleteFeeStructure(String id) =>
      _mutate('/finance/fee-structures/$id', method: 'DELETE');

  // POST /finance/fee-structures/bulk-delete {ids}
  Future<_BulkDeleteResult> bulkDeleteFeeStructures(List<String> ids) async {
    try {
      final Response<dynamic> res = await dio.post<dynamic>(
        '/finance/fee-structures/bulk-delete',
        data: <String, dynamic>{'ids': ids},
      );
      final dynamic data = res.data;
      int deleted = 0;
      int blocked = 0;
      if (data is Map<String, dynamic>) {
        final dynamic del = data['deleted'];
        final dynamic blk = data['blocked'];
        if (del is List) deleted = del.length;
        if (blk is List) blocked = blk.length;
      }
      return _BulkDeleteResult(deleted: deleted, blocked: blocked, error: '');
    } catch (e) {
      return _BulkDeleteResult(deleted: 0, blocked: 0, error: messageOf(e));
    }
  }

  // POST /finance/fee-structures/copy-to-year {fromAcademicYearId,toAcademicYearId}
  Future<({bool ok, String error})> copyFeeStructuresToYear({
    required String fromAcademicYearId,
    required String toAcademicYearId,
  }) =>
      _mutate('/finance/fee-structures/copy-to-year', method: 'POST',
          body: <String, dynamic>{
            'fromAcademicYearId': fromAcademicYearId,
            'toAcademicYearId': toAcademicYearId,
          });

  // POST /finance/fee-structures/override {studentId,feeStructureId,customAmount,reason}
  Future<({bool ok, String error})> overrideFeeStructure(
          Map<String, dynamic> body) =>
      _mutate('/finance/fee-structures/override', method: 'POST', body: body);

  // GET /school-levels — niveaux avec schoolLevelId (mapping fee_structures).
  Future<List<_Level>> schoolLevels() async {
    final dynamic data = await _getRaw('/school-levels');
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_Level.fromJson)
        .where((_Level l) => l.id.isNotEmpty && l.id != 'ALL')
        .toList();
  }

  // GET /pedagogy/academic-structure/classes?academicYearId=… — classes OFFICIELLES
  // (proxy web /api/academic-classes → même endpoint NestJS).
  Future<List<_Cls>> officialClasses(String yearId) async {
    final dynamic data = await _getRaw(
      '/pedagogy/academic-structure/classes',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_Cls.fromJson)
        .where((_Cls c) => c.id.isNotEmpty)
        .toList();
  }

  // GET /settings/academic-years — pour la modale copie inter-années (web getAcademicYears).
  Future<List<_YearOpt>> academicYears() async {
    final dynamic data = await _getRaw('/settings/academic-years');
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_YearOpt.fromJson)
        .where((_YearOpt y) => y.id.isNotEmpty)
        .toList();
  }

  // GET /finance/accounts?academicYearId&limit=9999[&classId]
  // (route NestJS réelle — le BFF web réécrit /api/finance/student-accounts)
  Future<List<_StudentAcc>> studentAccounts(String yearId, {String? classId}) async {
    final dynamic data = await _getRaw(
      '/finance/accounts',
      query: <String, dynamic>{
        'academicYearId': yearId,
        'limit': '9999',
        'classId': classId,
      },
    );
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_StudentAcc.fromJson)
        .where((_StudentAcc a) => a.studentId.isNotEmpty)
        .toList();
  }

  // Année académique active de secours — GET /academic-years/current
  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node =
        data['year'] is Map<String, dynamic> ? data['year'] as Map<String, dynamic> : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  static String messageOf(Object e) {
    if (e is DioException) {
      final dynamic data = e.response?.data;
      if (data is Map<String, dynamic>) {
        final dynamic msg = data['message'] ?? data['error'];
        if (msg is List && msg.isNotEmpty) return msg.first.toString();
        if (msg != null && '$msg'.isNotEmpty) return '$msg';
      }
      return 'Erreur réseau (${e.response?.statusCode ?? 'connexion'}) — vérifiez la connexion puis réessayez.';
    }
    return 'Une erreur inattendue est survenue.';
  }

  // ── Bas niveau ──
  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res =
          await dio.get<dynamic>(path, queryParameters: _clean(query));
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

  /// Mutation (POST / PATCH / DELETE) non silencieuse — retourne (ok, error).
  Future<({bool ok, String error})> _mutate(
    String path, {
    required String method,
    Map<String, dynamic>? body,
  }) async {
    try {
      switch (method) {
        case 'POST':
          await dio.post<dynamic>(path, data: body);
        case 'PATCH':
          await dio.patch<dynamic>(path, data: body);
        case 'DELETE':
          await dio.delete<dynamic>(path);
        default:
          await dio.post<dynamic>(path, data: body);
      }
      return (ok: true, error: '');
    } catch (e) {
      return (ok: false, error: messageOf(e));
    }
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }

  List<dynamic> _asList(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      final dynamic d = data['data'];
      if (d is List) return d;
    }
    return const <dynamic>[];
  }
}

class _BulkDeleteResult {
  const _BulkDeleteResult({
    required this.deleted,
    required this.blocked,
    required this.error,
  });

  final int deleted;
  final int blocked;
  final String error;
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles privés (parsing JSON tolérant)
// ═══════════════════════════════════════════════════════════════════════════

/// Niveau (GET /school-levels) — id = education_levels UUID, schoolLevelId =
/// UUID school_levels (vrai FK de fee_structures.levelId).
class _Level {
  final String id;
  final String code;
  final String label;
  final String name;
  final String schoolLevelId;

  const _Level({
    required this.id,
    required this.code,
    required this.label,
    required this.name,
    required this.schoolLevelId,
  });

  String get displayLabel =>
      label.isNotEmpty ? label : (code.isNotEmpty ? code : name);

  factory _Level.fromJson(Map<String, dynamic> json) => _Level(
        id: _s(json['id']),
        code: _s(json['code']),
        label: _s(json['label']),
        name: _s(json['name']),
        schoolLevelId: _s(json['schoolLevelId']),
      );
}

/// Classe officielle (GET /pedagogy/academic-structure/classes).
class _Cls {
  final String id;
  final String name;
  final String levelName;
  final String levelCode;
  final String schoolLevelId;

  const _Cls({
    required this.id,
    required this.name,
    required this.levelName,
    required this.levelCode,
    required this.schoolLevelId,
  });

  factory _Cls.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level =
        json['level'] is Map<String, dynamic> ? json['level'] as Map<String, dynamic> : const <String, dynamic>{};
    return _Cls(
      id: _s(json['id']),
      name: _s(json['name']),
      levelName: _s(level['name'] ?? level['label']),
      levelCode: _s(level['code']),
      schoolLevelId: _s(json['schoolLevelId']),
    );
  }
}

/// Année académique (GET /settings/academic-years).
class _YearOpt {
  final String id;
  final String name;

  const _YearOpt({required this.id, required this.name});

  factory _YearOpt.fromJson(Map<String, dynamic> json) => _YearOpt(
        id: _s(json['id']),
        name: _s(json['name'] ?? json['label']),
      );
}

/// Tranche d'une structure de frais.
class _Installment {
  final String id;
  final String label;
  final num amount;
  final String dueDate;
  final String dueDateType;
  final int? daysOffset;
  final int? orderIndex;

  const _Installment({
    required this.id,
    required this.label,
    required this.amount,
    required this.dueDate,
    required this.dueDateType,
    this.daysOffset,
    this.orderIndex,
  });

  factory _Installment.fromJson(Map<String, dynamic> json) => _Installment(
        id: _s(json['id']),
        label: _s(json['label']),
        amount: _n(json['amount']),
        dueDate: _s(json['dueDate']),
        dueDateType: _s(json['dueDateType']),
        daysOffset: json['daysOffset'] == null ? null : _i(json['daysOffset']),
        orderIndex: json['orderIndex'] == null ? null : _i(json['orderIndex']),
      );
}

/// Structure de frais (GET /finance/fee-structures).
class _Fee {
  final String id;
  final String name;
  final String feeType;
  final String customFeeTypeLabel;
  final num totalAmount;
  final bool isInstallment;
  final bool isMandatory;
  final String levelId;
  final String classId;
  final String academicClassId;
  final String levelDisplay;
  final String levelCode;
  final String academicClassName;
  final String className;
  final bool isActive;
  final List<_Installment> installments;

  const _Fee({
    required this.id,
    required this.name,
    required this.feeType,
    required this.customFeeTypeLabel,
    required this.totalAmount,
    required this.isInstallment,
    required this.isMandatory,
    required this.levelId,
    required this.classId,
    required this.academicClassId,
    required this.levelDisplay,
    required this.levelCode,
    required this.academicClassName,
    required this.className,
    required this.isActive,
    required this.installments,
  });

  factory _Fee.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level =
        json['level'] is Map<String, dynamic> ? json['level'] as Map<String, dynamic> : const <String, dynamic>{};
    final Map<String, dynamic> academicClass = json['academicClass'] is Map<String, dynamic>
        ? json['academicClass'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> physicalClass =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const <String, dynamic>{};
    final dynamic rawInstallments = json['structureInstallments'];
    final List<_Installment> installments = rawInstallments is List
        ? rawInstallments
            .whereType<Map<String, dynamic>>()
            .map(_Installment.fromJson)
            .toList()
        : const <_Installment>[];
    return _Fee(
      id: _s(json['id']),
      name: _s(json['name']),
      feeType: _s(json['feeType']),
      customFeeTypeLabel: _s(json['customFeeTypeLabel']),
      totalAmount: _n(json['totalAmount']),
      isInstallment: _b(json['isInstallment']),
      isMandatory: _b(json['isMandatory'], def: true),
      levelId: _s(json['levelId']),
      classId: _s(json['classId']),
      academicClassId: _s(json['academicClassId']),
      levelDisplay: level['label'] != null
          ? _s(level['label'])
          : (level['code'] != null
              ? _s(level['code'])
              : _s(level['name'])),
      levelCode: _s(level['code']),
      academicClassName: _s(academicClass['name']),
      className: _s(physicalClass['name']),
      // Exact web FeeOverrideModal : seuls les frais actifs sont proposés.
      isActive: json['isActive'] == true,
      installments: installments,
    );
  }
}

/// Compte élève (GET /finance/accounts) — structure
/// {id, studentId, student: {firstName, lastName, matricule, studentEnrollments}}.
class _StudentAcc {
  final String studentId;
  final String firstName;
  final String lastName;
  final String matricule;
  final List<String> enrollmentClassIds;

  const _StudentAcc({
    required this.studentId,
    required this.firstName,
    required this.lastName,
    required this.matricule,
    required this.enrollmentClassIds,
  });

  String get displayLabel {
    final String name = '${lastName.toUpperCase()} ${_cap(firstName)}'.trim();
    return matricule.isEmpty ? name : '$name ($matricule)';
  }

  factory _StudentAcc.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic> ? json['student'] as Map<String, dynamic> : const <String, dynamic>{};
    final dynamic enrollments = student['studentEnrollments'] ?? json['studentEnrollments'];
    final List<String> classIds = <String>[];
    if (enrollments is List) {
      for (final dynamic e in enrollments) {
        if (e is Map<String, dynamic>) {
          final String cid = _s(e['classId']);
          if (cid.isNotEmpty) classIds.add(cid);
        }
      }
    }
    return _StudentAcc(
      studentId: _s(json['studentId'] ?? student['id'] ?? json['id']),
      firstName: _s(student['firstName']),
      lastName: _s(student['lastName']),
      matricule: _s(student['matricule'] ?? student['studentCode']),
      enrollmentClassIds: classIds,
    );
  }
}

// ── Helpers de parsing tolérant ──
String _s(dynamic v) => v is String ? v : (v == null ? '' : '$v');

num _n(dynamic v, [num def = 0]) {
  if (v is num) return v;
  if (v is String) {
    final num? parsed = num.tryParse(v.replaceAll(' ', '').replaceAll(',', '.'));
    if (parsed != null) return parsed;
  }
  return def;
}

int? _i(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

bool _b(dynamic v, {bool def = false}) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final String s = v.toLowerCase();
    if (s == 'true' || s == '1') return true;
    if (s == 'false' || s == '0') return false;
  }
  return def;
}

String _cap(String v) =>
    v.isEmpty ? v : '${v[0].toUpperCase()}${v.substring(1).toLowerCase()}';
