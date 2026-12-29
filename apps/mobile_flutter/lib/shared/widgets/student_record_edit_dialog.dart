import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// apiClientProvider est défini dans auth_controller (ApiClient expose .dio).
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Modal « Corriger la fiche élève » — miroir du StudentNameEditModal web
// (GradingSheet.tsx, saisie des notes).
//
// ⭐ 2026-12-11 (demande promoteur) — FORMAT PAYSAGE : le web affichait ce
//    modal en colonne verticale étroite (max-w-md) qui dépassait l'écran dès
//    que la section parent s'affichait. Ici le dialogue est PAYSAGE :
//    large, corps sur 2 colonnes (identité à gauche / parent à droite),
//    hauteur plafonnée à 88 % de l'écran avec défilement interne — le
//    contenu ne dépasse plus jamais l'écran, en portrait comme en paysage.
//
// Mêmes endpoints NestJS que le web :
//   • GET  /students/:id → valeurs exactes firstName/lastName + sexe +
//     responsables (studentGuardians.guardian) ;
//   • PUT  /students/:id { firstName, lastName, gender? } → persisté en base,
//     le nom est recalculé PARTOUT (fiches, registre, bulletins, finance…) ;
//   • PUT  /students/:id/guardians/:guardianId { phone } pour chaque
//     responsable dont le numéro a réellement changé ;
//   • POST /students/:id/guardians (createAccount: false) quand AUCUN parent
//     n'est lié — mini-formulaire prénom/nom/relation/numéro, sans création
//     de compte ni SMS (correction rapide de saisie, parité web 2026-12-12).
// ═══════════════════════════════════════════════════════════════════════════

/// Résultat du modal — nouveau nom complet (« NOM Prénom », même format que
/// grades.service.ts) pour mise à jour immédiate de la ligne affichée.
class StudentRecordEditResult {
  const StudentRecordEditResult({
    required this.fullName,
    this.savedPhones = 0,
    this.savedGuardianNames = 0,
    this.createdGuardian = false,
    this.newSportAptitude,
  });

  final String fullName;
  final int savedPhones;
  /// ⭐ 2026-12-23 (demande promoteur) — nombre de responsables dont le nom
  /// ou le prénom a été corrigé (PUT guardians accepte firstName/lastName).
  final int savedGuardianNames;
  final bool createdGuardian;
  /// ⭐ 2026-12-29 — SANTÉ & SPORT : aptitude persistée/confirmée par ce
  /// dialogue ('APTE' | 'INAPTE' — null si non renseignée) pour que
  /// l'appelant puisse rafraîchir ses badges EPS immédiatement.
  final String? newSportAptitude;
}

/// Responsable (parent/tuteur) affiché dans le modal — parité GuardianRow web.
class _GuardianRow {
  _GuardianRow({
    required this.guardianId,
    required this.name,
    required this.relationship,
    required this.phone,
    required this.isPrimary,
    this.firstName = '',
    this.lastName = '',
  });

  final String guardianId;
  final String name;
  final String relationship;
  final String phone;
  final bool isPrimary;
  /// ⭐ 2026-12-23 — prénom/nom d'origine (base) : l'édition des noms des
  /// parents est désormais permise (demande promoteur, Mes classes).
  final String firstName;
  final String lastName;
}

/// Normalise un sexe stocké en base vers 'M' | 'F' | '' (parité web
/// normalizeGender : MALE/MASCULIN/GARÇON → M, FEMALE/FÉMININ/FILLE → F).
String _normalizeGender(Object? raw) {
  final String g = (raw ?? '').toString().trim().toUpperCase();
  if (g.startsWith('M') || g == 'MALE' || g == 'MASCULIN' || g == 'GARCON' || g == 'GARÇON') return 'M';
  if (g.startsWith('F') || g == 'FEMALE' || g == 'FEMININ' || g == 'FÉMININ' || g == 'FILLE') return 'F';
  return '';
}

/// Ouvre le modal paysage « Corriger la fiche élève ». Renvoie le résultat
/// (nouveau nom) si un enregistrement a réussi, sinon null.
Future<StudentRecordEditResult?> showStudentRecordEditDialog(
  BuildContext context, {
  required WidgetRef ref,
  required String studentId,
  required String studentName,
  String? matricule,
}) {
  return showDialog<StudentRecordEditResult>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext ctx) => _StudentRecordEditDialog(
      studentId: studentId,
      studentName: studentName,
      matricule: matricule,
      dio: ref.read(apiClientProvider).dio,
    ),
  );
}

class _StudentRecordEditDialog extends StatefulWidget {
  const _StudentRecordEditDialog({
    required this.studentId,
    required this.studentName,
    required this.matricule,
    required this.dio,
  });

  final String studentId;
  final String studentName;
  final String? matricule;
  final Dio dio;

  @override
  State<_StudentRecordEditDialog> createState() => _StudentRecordEditDialogState();
}

class _StudentRecordEditDialogState extends State<_StudentRecordEditDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  final TextEditingController _firstCtrl = TextEditingController();
  final TextEditingController _lastCtrl = TextEditingController();
  // Nouveau parent (aucun responsable lié) — parité web 2026-12-12.
  final TextEditingController _newGFirstCtrl = TextEditingController();
  final TextEditingController _newGLastCtrl = TextEditingController();
  final TextEditingController _newGPhoneCtrl = TextEditingController();

  String _gender = ''; // '' | 'M' | 'F'
  // ⭐ 2026-12-29 — SANTÉ & SPORT (demande promoteur : « ajouter la section
  // santé sport pour notifier si l'élève est apte ou inapte afin que
  // l'enseignant même puisse modifier cela ») — parité du modal web :
  // null = non renseigné (aucune écriture), sinon 'APTE' | 'INAPTE'.
  // Persistance PUT /students/:id/medical → « INAPTE » rouge sur l'EPS
  // partout (saisie, validation, registre, rattrapage, moyennes, bulletins).
  String? _sportAptitude;
  String? _initialSportAptitude;
  String _initialAptitudeComment = '';
  final TextEditingController _aptitudeCommentCtrl = TextEditingController();
  String _newGRel = 'PÈRE';
  List<_GuardianRow> _guardians = <_GuardianRow>[];
  final Map<String, TextEditingController> _phoneCtrls = <String, TextEditingController>{};
  // ⭐ 2026-12-23 — prénom/nom des responsables EXISTANTS éditables
  // (demande promoteur : « nom, prénom de parents et contact des parents »).
  final Map<String, TextEditingController> _gFirstCtrls = <String, TextEditingController>{};
  final Map<String, TextEditingController> _gLastCtrls = <String, TextEditingController>{};

  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _firstCtrl.dispose();
    _lastCtrl.dispose();
    _newGFirstCtrl.dispose();
    _newGLastCtrl.dispose();
    _newGPhoneCtrl.dispose();
    _aptitudeCommentCtrl.dispose();
    for (final TextEditingController c in _phoneCtrls.values) {
      c.dispose();
    }
    for (final TextEditingController c in _gFirstCtrls.values) {
      c.dispose();
    }
    for (final TextEditingController c in _gLastCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Response<dynamic> res =
          await widget.dio.get<dynamic>('/students/${widget.studentId}');
      // Tolère l'enveloppe { data: {...} } comme le corps brut (parité web).
      dynamic payload = res.data;
      if (payload is Map<String, dynamic> &&
          payload['data'] is Map<String, dynamic>) {
        payload = payload['data'];
      }
      final Map<String, dynamic> s = payload is Map<String, dynamic>
          ? payload
          : <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _firstCtrl.text = (s['firstName'] ?? '').toString();
        _lastCtrl.text = (s['lastName'] ?? '').toString();
        _gender = _normalizeGender(s['gender']);
        // ⭐ SANTÉ & SPORT : aptitude renvoyée par GET /students/:id
        //    (include complet du modèle Student côté API).
        final String rawApt = (s['sportAptitude'] ?? '').toString().trim().toUpperCase();
        _sportAptitude = (rawApt == 'APTE' || rawApt == 'INAPTE') ? rawApt : null;
        _initialSportAptitude = _sportAptitude;
        _aptitudeCommentCtrl.text = (s['sportAptitudeComment'] ?? '').toString();
        _initialAptitudeComment = _aptitudeCommentCtrl.text.trim();
        final List<dynamic> sgs = (s['studentGuardians'] as List<dynamic>? ?? <dynamic>[])
            .where((dynamic sg) =>
                sg is Map && ((sg['guardian'] as Map?)?['id'] != null))
            .toList();
        for (final TextEditingController c in _phoneCtrls.values) {
          c.dispose();
        }
        for (final TextEditingController c in _gFirstCtrls.values) {
          c.dispose();
        }
        for (final TextEditingController c in _gLastCtrls.values) {
          c.dispose();
        }
        _phoneCtrls.clear();
        _gFirstCtrls.clear();
        _gLastCtrls.clear();
        final List<_GuardianRow> rows = sgs.map((dynamic sg) {
          final Map<dynamic, dynamic> m = sg as Map<dynamic, dynamic>;
          final Map<dynamic, dynamic> g = m['guardian'] as Map<dynamic, dynamic>;
          final String gFirst = (g['firstName'] ?? '').toString();
          final String gLast = (g['lastName'] ?? '').toString();
          return _GuardianRow(
            guardianId: g['id'].toString(),
            name: '$gFirst $gLast'.trim(),
            relationship: (m['relationship'] ?? '').toString(),
            phone: (g['phone'] ?? '').toString(),
            isPrimary: m['isPrimary'] == true,
            firstName: gFirst,
            lastName: gLast,
          );
        }).toList();
        // Tri : primaire d'abord, puis nom (parité web).
        rows.sort((_GuardianRow a, _GuardianRow b) {
          if (a.isPrimary != b.isPrimary) return a.isPrimary ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
        _guardians = rows;
        for (final _GuardianRow g in _guardians) {
          _phoneCtrls[g.guardianId] = TextEditingController(text: g.phone);
          _gFirstCtrls[g.guardianId] = TextEditingController(text: g.firstName);
          _gLastCtrls[g.guardianId] = TextEditingController(text: g.lastName);
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = "Impossible de charger la fiche de l'élève.";
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    final String fn = _firstCtrl.text.trim();
    final String ln = _lastCtrl.text.trim();
    if (fn.isEmpty || ln.isEmpty) {
      setState(() => _error = 'Le prénom et le nom sont tous deux obligatoires.');
      return;
    }
    // Nouveau parent : si l'un des champs est rempli, prénom + nom + numéro
    // sont requis ensemble (parité web).
    final bool newGFilled = _newGFirstCtrl.text.trim().isNotEmpty ||
        _newGLastCtrl.text.trim().isNotEmpty ||
        _newGPhoneCtrl.text.trim().isNotEmpty;
    if (_guardians.isEmpty && newGFilled) {
      if (_newGFirstCtrl.text.trim().isEmpty ||
          _newGLastCtrl.text.trim().isEmpty ||
          _newGPhoneCtrl.text.trim().isEmpty) {
        setState(() => _error =
            'Pour ajouter le parent : le prénom, le nom et le numéro sont tous requis.');
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // PUT /students/:id — le sexe n'est envoyé QUE s'il est défini (M/F),
      // l'absence laisse le champ inchangé (parité DTO web).
      final Map<String, dynamic> payload = <String, dynamic>{
        'firstName': fn,
        'lastName': ln,
      };
      if (_gender == 'M' || _gender == 'F') payload['gender'] = _gender;
      await widget.dio.put<dynamic>('/students/${widget.studentId}', data: payload);

      // Erreurs partielles : champs annexes (parents, santé sport) — la fiche
      // élève reste enregistrée, le détail est affiché (pas de faux succès).
      final List<String> phoneErrors = <String>[];

      // ⭐ 2026-12-29 — SANTÉ & SPORT : aptitude sportive (APTE/INAPTE).
      // Écriture UNIQUEMENT si l'enseignant a réellement changé la valeur ou
      // le motif — PUT /students/:id/medical (même endpoint que la fiche
      // médicale) : horodatage auto (sportAptitudeDate) + purge du motif au
      // retour APTE côté serveur. Une fois persisté, tout le système reflète
      // le statut : cellule EPS « INAPTE » rouge verrouillée (saisie,
      // validation, registre, rattrapage), EPS exclue des moyennes/rangs,
      // bulletins + PDF — propagation DB immédiate (miroir modal web).
      String? savedAptitude;
      if (_sportAptitude == 'APTE' || _sportAptitude == 'INAPTE') {
        final bool aptChanged = _sportAptitude != _initialSportAptitude ||
            _aptitudeCommentCtrl.text.trim() != _initialAptitudeComment;
        if (aptChanged) {
          try {
            await widget.dio.put<dynamic>(
              '/students/${widget.studentId}/medical',
              data: <String, dynamic>{
                'sportAptitude': _sportAptitude,
                'sportAptitudeComment': _sportAptitude == 'INAPTE'
                    ? (_aptitudeCommentCtrl.text.trim().isEmpty
                        ? null
                        : _aptitudeCommentCtrl.text.trim())
                    : null,
              },
            );
            savedAptitude = _sportAptitude;
          } catch (err) {
            phoneErrors.add('Santé sport : ${_errMsg(err)}');
          }
        } else {
          savedAptitude = _sportAptitude; // inchangé — remonté pour l'UI
        }
      }

      // Téléphones + NOMS des responsables : PUT par responsable uniquement
      // si quelque chose a réellement changé (parité UpdateGuardianDto :
      // firstName, lastName, phone, email, address).
      int changedPhones = 0;
      int changedNames = 0;
      for (final _GuardianRow sg in _guardians) {
        final String nextPhone = (_phoneCtrls[sg.guardianId]?.text ?? '').trim();
        final String nextFirst = (_gFirstCtrls[sg.guardianId]?.text ?? '').trim();
        final String nextLast = (_gLastCtrls[sg.guardianId]?.text ?? '').trim();
        final bool phoneChanged = nextPhone != sg.phone;
        final bool namesChanged = nextFirst != sg.firstName || nextLast != sg.lastName;
        if (!phoneChanged && !namesChanged) continue;
        if (phoneChanged) changedPhones += 1;
        if (namesChanged) changedNames += 1;
        if (nextFirst.isEmpty || nextLast.isEmpty) {
          phoneErrors.add(
              '${sg.name.isEmpty ? 'Responsable' : sg.name} : le prénom et le nom du parent sont requis.');
          continue;
        }
        try {
          await widget.dio.put<dynamic>(
            '/students/${widget.studentId}/guardians/${sg.guardianId}',
            data: <String, dynamic>{
              'firstName': nextFirst,
              'lastName': nextLast,
              if (phoneChanged) 'phone': nextPhone,
            },
          );
        } catch (err) {
          phoneErrors.add(
              '${sg.name.isEmpty ? 'Responsable' : sg.name} : ${_errMsg(err)}');
        }
      }

      // Aucun responsable lié + formulaire rempli → CRÉER le parent
      // (POST /students/:id/guardians, isPrimary, createAccount: false).
      bool createdGuardian = false;
      if (_guardians.isEmpty && _newGPhoneCtrl.text.trim().isNotEmpty) {
        try {
          await widget.dio.post<dynamic>(
            '/students/${widget.studentId}/guardians',
            data: <String, dynamic>{
              'firstName': _newGFirstCtrl.text.trim(),
              'lastName': _newGLastCtrl.text.trim(),
              'relationship': _newGRel.isEmpty ? 'TUTEUR' : _newGRel,
              'phone': _newGPhoneCtrl.text.trim(),
              'isPrimary': true,
              'createAccount': false,
            },
          );
          createdGuardian = true;
        } catch (err) {
          phoneErrors.add('Parent : ${_errMsg(err)}');
        }
      }

      if (!mounted) return;
      final StudentRecordEditResult result = StudentRecordEditResult(
        // Format d'affichage « NOM Prénom » (grades.service.ts).
        fullName: '$ln $fn'.trim(),
        savedPhones: changedPhones,
        savedGuardianNames: changedNames,
        createdGuardian: createdGuardian,
        newSportAptitude: savedAptitude,
      );
      if (phoneErrors.isNotEmpty) {
        // La fiche élève est enregistrée ; seuls certains champs parents ont
        // échoué — on affiche le détail plutôt qu'un faux succès (parité web).
        setState(() {
          _saving = false;
          _error = 'Fiche élève enregistrée, mais certaines données parents ont '
              'échoué : ${phoneErrors.join('  •  ')}';
        });
        return;
      }
      Navigator.of(context).pop(result);
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _errMsg(err).isEmpty
            ? 'Échec de la mise à jour. Veuillez réessayer.'
            : _errMsg(err);
      });
    }
  }

  /// Message d'erreur backend lisible (parité web : message/error/tableau).
  String _errMsg(Object err) {
    if (err is DioException) {
      final dynamic data = err.response?.data;
      if (data is Map) {
        final dynamic m = data['message'] ?? data['error'];
        if (m is List && m.isNotEmpty) return m.map((dynamic e) => e.toString()).join('  •  ');
        if (m is String && m.isNotEmpty) return m;
      }
      if (err.message != null && err.message!.isNotEmpty) return err.message!;
    }
    return err.toString();
  }

  // ── Helpers UI ──────────────────────────────────────────────────────────
  InputDecoration _dec(String hint, {String? label}) => InputDecoration(
        labelText: label,
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
        labelStyle: const TextStyle(
            fontSize: 11, fontWeight: FontWeight.w600, color: HelmPalette.graphite500),
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(HelmRadius.field),
            borderSide: const BorderSide(color: HelmPalette.borderInput)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(HelmRadius.field),
            borderSide: const BorderSide(color: HelmPalette.borderInput)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(HelmRadius.field),
            borderSide: const BorderSide(color: HelmPalette.navy700, width: 1.4)),
      );

  Widget _fieldLabel(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: Text(text,
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite700)),
      );

  @override
  Widget build(BuildContext context) {
    final Size size = MediaQuery.sizeOf(context);
    final double maxH = size.height * 0.88;
    // PAYSAGE : le dialogue occupe la largeur utile (2 colonnes dès 480 px).
    final bool twoCols = size.width >= 480;
    final double dialogW = twoCols ? 660 : size.width * 0.94;

    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: EdgeInsets.symmetric(
          horizontal: (size.width - dialogW) / 2 < 16 ? 16 : (size.width - dialogW) / 2,
          vertical: 18),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        // ⭐ fix modale (P2) : champs texte présents → le dialogue se réduit
        //    au-dessus du clavier, le pied « Annuler / Enregistrer » reste
        //    visible et le corps reste défilable.
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: dialogW, maxHeight: maxH),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // ── En-tête dégradé (parité visuelle web) ──
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: <Color>[Color(0xFF2563EB), Color(0xFF4F46E5)]),
                borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(16), topRight: Radius.circular(16)),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.edit_outlined, size: 18, color: Colors.white),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Corriger la fiche élève',
                            style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white)),
                        Text(
                          widget.studentName +
                              (widget.matricule != null && widget.matricule!.isNotEmpty
                                  ? ' · ${widget.matricule}'
                                  : ''),
                          style: TextStyle(
                              fontSize: 10.5,
                              color: Colors.white.withValues(alpha: 0.85)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _saving ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18, color: Colors.white),
                    tooltip: 'Fermer',
                  ),
                ],
              ),
            ),

            // ── Corps défilable — 2 colonnes (paysage) ──
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      // Bandeau : portée de la correction (parité web).
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(HelmRadius.field),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Icon(Icons.info_outline,
                                size: 14, color: Color(0xFF3B82F6)),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                "La correction est enregistrée sur la fiche de l'élève "
                                'et prend effet partout dans le système (fiches de '
                                'saisie, bulletins, registre, finance…).',
                                style: TextStyle(
                                    fontSize: 10.5,
                                    color: Color(0xFF1E40AF),
                                    height: 1.35),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (_loading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 28),
                          child: Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2.4),
                            ),
                          ),
                        )
                      else
                        twoCols
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Expanded(child: _identityColumn()),
                                  const SizedBox(width: 18),
                                  Expanded(child: _parentColumn()),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  _identityColumn(),
                                  const SizedBox(height: 14),
                                  _parentColumn(),
                                ],
                              ),
                      // ⭐ 2026-12-29 — SANTÉ & SPORT : section pleine largeur
                      // sous les deux colonnes (parité du modal web) —
                      // l'enseignant bascule APTE/INAPTE directement ici.
                      if (!_loading) ...<Widget>[
                        const SizedBox(height: 14),
                        _healthSportSection(),
                      ],
                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF1F2),
                            borderRadius: BorderRadius.circular(HelmRadius.field),
                            border: Border.all(color: const Color(0xFFFECDD3)),
                          ),
                          child: Text(_error!,
                              style: const TextStyle(
                                  fontSize: 10.5,
                                  color: Color(0xFFBE123C),
                                  height: 1.35)),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),

            // ── Pied : Annuler / Enregistrer (toujours visible) ──
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(16), bottomRight: Radius.circular(16)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: _saving || _loading
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Annuler',
                        style: TextStyle(
                            color: HelmPalette.graphite700,
                            fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                          colors: <Color>[Color(0xFF2563EB), Color(0xFF4F46E5)]),
                      borderRadius: BorderRadius.circular(HelmRadius.field),
                    ),
                    child: TextButton(
                      onPressed: (_saving || _loading) ? null : _save,
                      style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 18, vertical: 10)),
                      child: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Text('Enregistrer',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800)),
                    ),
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

  // ── Colonne gauche : identité (Prénom / Nom / Sexe) ──
  Widget _identityColumn() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _fieldLabel('Prénom(s)'),
          TextFormField(
            controller: _firstCtrl,
            enabled: !_saving,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            decoration: _dec('Prénom de l\u2019élève'),
          ),
          const SizedBox(height: 12),
          _fieldLabel('Nom'),
          TextFormField(
            controller: _lastCtrl,
            enabled: !_saving,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            decoration: _dec('Nom de l\u2019élève'),
          ),
          const SizedBox(height: 12),
          _fieldLabel('Sexe'),
          DropdownButtonFormField<String>(
            value: _gender,
            onChanged: _saving
                ? null
                : (String? v) =>
                    setState(() => _gender =
                        (v == 'M' || v == 'F') ? (v ?? '') : ''),
            items: const <DropdownMenuItem<String>>[
              DropdownMenuItem<String>(value: '', child: Text('Non renseigné', style: TextStyle(fontSize: 12.5))),
              DropdownMenuItem<String>(value: 'M', child: Text('Masculin (M)', style: TextStyle(fontSize: 12.5))),
              DropdownMenuItem<String>(value: 'F', child: Text('Féminin (F)', style: TextStyle(fontSize: 12.5))),
            ],
            decoration: _dec(''),
            icon: const Icon(Icons.expand_more, size: 18),
            isDense: true,
          ),
        ],
      );

  // ── Santé Sport : aptitude EPS (APTE / INAPTE) — parité modal web ──
  // L'enseignant bascule directement ici ; persisté via PUT
  // /students/:id/medical → « INAPTE » rouge sur l'EPS partout (saisie,
  // validation, registre, rattrapage, moyennes, bulletins, PDF).
  Widget _healthSportSection() {
    final bool isInapte = _sportAptitude == 'INAPTE';
    final bool isApte = _sportAptitude == 'APTE';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(HelmRadius.field),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.health_and_safety_outlined,
                  size: 14, color: Color(0xFF0F766E)),
              const SizedBox(width: 6),
              const Expanded(
                child: Text('Santé sport — aptitude EPS',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite700)),
              ),
              if (isApte || isInapte)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: isInapte
                        ? const Color(0xFFFFE4E6)
                        : const Color(0xFFD1FAE5),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    isInapte
                        ? 'INAPTE — non noté en EPS'
                        : 'APTE — noté en EPS',
                    style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: isInapte
                            ? const Color(0xFF9F1239)
                            : const Color(0xFF065F46)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: _aptitudeCard(
                  value: 'APTE',
                  selected: isApte,
                  title: 'APTE',
                  subtitle: 'Participe à l\u2019Éducation Physique',
                  selectedColor: const Color(0xFF065F46),
                  selectedBg: const Color(0xFFECFDF5),
                  selectedBorder: const Color(0xFF059669),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _aptitudeCard(
                  value: 'INAPTE',
                  selected: isInapte,
                  title: 'INAPTE',
                  subtitle: 'Dispensé — non noté en EPS',
                  selectedColor: const Color(0xFF9F1239),
                  selectedBg: const Color(0xFFFFF1F2),
                  selectedBorder: const Color(0xFFE11D48),
                ),
              ),
            ],
          ),
          if (isInapte) ...<Widget>[
            const SizedBox(height: 10),
            TextFormField(
              controller: _aptitudeCommentCtrl,
              enabled: !_saving,
              style: const TextStyle(
                  fontSize: 12.5, fontWeight: FontWeight.w600),
              decoration: _dec(
                  'ex. entorse de la cheville — dispense du trimestre',
                  label: 'Motif (note médicale, blessure…)'),
            ),
          ],
          const SizedBox(height: 8),
          const Text(
            'INAPTE : la cellule EPS est verrouillée (« INAPTE » rouge), '
            'l\u2019EPS est exclue de ses moyennes, rangs et bulletins — '
            'partout et immédiatement.',
            style: TextStyle(
                fontSize: 10, color: Color(0xFF64748B), height: 1.35),
          ),
        ],
      ),
    );
  }

  /// Carte de sélection APTE / INAPTE (miroir des cartes radio du
  /// StudentMedicalPanel web).
  Widget _aptitudeCard({
    required String value,
    required bool selected,
    required String title,
    required String subtitle,
    required Color selectedColor,
    required Color selectedBg,
    required Color selectedBorder,
  }) {
    return GestureDetector(
      onTap: _saving
          ? null
          : () => setState(() => _sportAptitude = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? selectedBg : Colors.white,
          borderRadius: BorderRadius.circular(HelmRadius.field),
          border: Border.all(
              color: selected ? selectedBorder : HelmPalette.borderInput,
              width: selected ? 1.4 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 13,
                  color: selected ? selectedColor : HelmPalette.graphite500,
                ),
                const SizedBox(width: 5),
                Text(title,
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: selected ? selectedColor : const Color(0xFF475569))),
              ],
            ),
            const SizedBox(height: 3),
            Text(subtitle,
                style: TextStyle(
                    fontSize: 9.5,
                    color: selected
                        ? selectedColor
                        : HelmPalette.graphite500,
                    height: 1.25)),
          ],
        ),
      ),
    );
  }

  // ── Colonne droite : parents — noms + contact (TOUJOURS visible) ──
  // ⭐ 2026-12-23 (demande promoteur, Mes classes) : le nom et le prénom des
  //    parents sont désormais éditables en plus du contact.
  Widget _parentColumn() {
    if (_guardians.isNotEmpty) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(HelmRadius.field),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('Parents — noms et contact',
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite700)),
            const SizedBox(height: 10),
            for (final _GuardianRow g in _guardians) ...<Widget>[
              Text(
                (g.name.isEmpty ? 'Responsable' : g.name) +
                    (g.relationship.isNotEmpty ? ' · ${g.relationship}' : '') +
                    (g.isPrimary ? ' · principal' : ''),
                style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextFormField(
                      controller: _gFirstCtrls[g.guardianId],
                      enabled: !_saving,
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600),
                      decoration: _dec('Prénom du parent'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _gLastCtrls[g.guardianId],
                      enabled: !_saving,
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600),
                      decoration: _dec('Nom du parent'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TextFormField(
                controller: _phoneCtrls[g.guardianId],
                enabled: !_saving,
                keyboardType: TextInputType.phone,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                decoration: _dec('Contact — ex. +229 97 00 00 00'),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      );
    }
    // Aucun parent lié → mini-formulaire de création (parité web 2026-12-12).
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(HelmRadius.field),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Text('Parents — noms et contact',
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700)),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(HelmRadius.field),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: const Text(
              "Aucun parent n'est lié à cet élève — remplissez ce formulaire "
              "pour l'ajouter avec son numéro (aucun compte utilisateur ne "
              'sera créé).',
              style: TextStyle(
                  fontSize: 10, color: Color(0xFF92400E), height: 1.35),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: TextFormField(
                  controller: _newGFirstCtrl,
                  enabled: !_saving,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  decoration: _dec('Prénom'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: _newGLastCtrl,
                  enabled: !_saving,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  decoration: _dec('Nom'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _newGRel,
                  onChanged: _saving
                      ? null
                      : (String? v) => setState(() => _newGRel = v ?? 'PÈRE'),
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem<String>(value: 'PÈRE', child: Text('Père', style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(value: 'MÈRE', child: Text('Mère', style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(value: 'TUTEUR', child: Text('Tuteur', style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(value: 'TUTRICE', child: Text('Tutrice', style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(value: 'AUTRE', child: Text('Autre', style: TextStyle(fontSize: 12.5))),
                  ],
                  decoration: _dec(''),
                  icon: const Icon(Icons.expand_more, size: 18),
                  isDense: true,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: _newGPhoneCtrl,
                  enabled: !_saving,
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  decoration: _dec('ex. +229 97 00 00 00'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
