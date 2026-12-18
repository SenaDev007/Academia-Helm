import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/helm_palette.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';
import '../../../shared/widgets/zoomable_table.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Cahier Journal & Fiches Pédagogiques (CahierJournalFichesContainer.tsx +
// CahierJournalTab.tsx + PedagogicalSheetsTab.tsx + CatalogueTab.tsx web).
//   Sous-onglets : Cahier Journal · Fiches Pédagogiques · Catalogue
//   • POST /pedagogy-space/cahier-journal (get-or-create) + PUT (autosave 10 s)
//   • GET /cahier-journal/{id}/fiches (stats « fiches à préparer »)
//   • POST /submit-with-fiches {dayRange} — email + WhatsApp + SMS
//   • GET /subjects/available + /hr/school-directors/by-level (visas)
//   • POST /pedagogy-space/homeworks (devoirs liés à la semaine)
//   • Fiches : GET/POST/PUT/DELETE /fiches + submit + export-pdf +
//     previous-years + duplicate-to-year
//   • Catalogue : GET /pedagogy-space/catalogue (arbre classe→année→trim→mois)
// ═══════════════════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ HELPERS PARTAGÉS — miroirs EXACTS du web (cahier-sous-matieres.ts +
//    maternelle-domaines.ts). Ces fonctions pilotent : les libellés abrégés
//    EST/EPS, les suggestions de sous-matières, le marquage auto MATH/EPS/EST,
//    la grille maternelle (domaines officiels) et la résolution du type de
//    fiche maternelle (DOMAINE_1..5 automatique selon la matière).
// ═══════════════════════════════════════════════════════════════════════════

/// Normalisation web (cahier-sous-matieres.ts normalizeSousMatiere) :
/// minuscules + accents retirés + parenthèses/non-alnum → espaces.
String pedaNormFr(String s) {
  String out = s.toLowerCase();
  final StringBuffer b = StringBuffer();
  const Map<String, String> accents = <String, String>{
    'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'à': 'a', 'â': 'a', 'ä': 'a',
    'ù': 'u', 'û': 'u', 'ü': 'u', 'î': 'i', 'ï': 'i', 'ô': 'o', 'ö': 'o',
    'ç': 'c', 'ÿ': 'y', 'æ': 'ae', 'œ': 'oe',
  };
  for (final int rune in out.runes) {
    b.write(accents[String.fromCharCode(rune)] ?? String.fromCharCode(rune));
  }
  out = b.toString().replaceAll(RegExp(r'\([^)]*\)'), ' ');
  out = out.replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
  return out.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Affichage abrégé (affichageMatiere web) : EST / EPS — AFFICHAGE seul, les
/// clés de données restent les noms complets.
String pedaAffichageMatiere(String nom) {
  final String n = pedaNormFr(nom);
  if (n.isEmpty) return nom;
  if (n == 'education scientifique et technologique' || n == 'est') return 'EST';
  if (n == 'education physique et sportive' || n == 'eps') return 'EPS';
  return nom;
}

/// Matières « fiche sans sous-matière » (estMatiereFicheSansSousMatiere web) :
/// MATH / EPS / EST → marquage « Fiche à préparer » EN UN CLIC, sans nom.
bool pedaMatiereFicheSansSousMatiere(String colonneMatiere) {
  final String n = pedaNormFr(colonneMatiere);
  if (n.isEmpty) return false;
  final bool isMath = RegExp(r'\bmath').hasMatch(n) ||
      n.contains('calcul') ||
      n.contains('numeratio') ||
      n.contains('geometrie') ||
      n == 'maths';
  final bool isEps = RegExp(r'\beps\b').hasMatch(n) ||
      n.contains('education physique') ||
      n.contains('physical') ||
      n.contains('sport') ||
      n.contains('athletis') ||
      n.contains('gymnastiq');
  final bool isEst = n.contains('education scientifique') ||
      n.contains('scientifique') ||
      n.contains('technologi') ||
      n.contains('science') ||
      RegExp(r'\best\b').hasMatch(n);
  return isMath || isEps || isEst;
}

/// Catalogue canonique des sous-matières (SOUS_MATIERES_CATALOGUE web) :
/// colonnes → (sheetType, sous-matières officielles + variantes).
const List<(String, List<String>, List<String>)> _pedaSousMatieresCatalogue =
    <(String, List<String>, List<String>)>[
  (
    'FRANCAIS',
    <String>['Français', 'Francais'],
    <String>[
      'Dictée', 'Grammaire', 'Conjugaison', 'Communication orale',
      'Orthographe', 'Lecture', 'Expression écrite', 'Graphisme/Écriture',
      'Combinatoire', 'Expression écrite (imprégnation)',
      'Expression écrite (premier jet)',
      // Variantes d'autocomplétion :
      'Lecture oralisée', 'Lecture silencieuse', 'Dictée préparée',
      'Dictée-recherche', 'Vocabulaire thématique', 'Vocabulaire systématique',
      'Vocabulaire fonctionnel',
    ],
  ),
  (
    'ES',
    <String>['Éducation sociale', 'Education sociale'],
    <String>['Morale', 'Civisme', 'Histoire', 'Géographie'],
  ),
  (
    'EA',
    <String>[
      'Éducation artistique', 'Education artistique',
      'Éducation artistique plastique', 'Éducation artistique vivante',
    ],
    <String>['Chant', 'Poésie', 'Dessin', 'Conte', 'Couture', 'Atelier',
      'Art dramatique'],
  ),
];

/// Suggestions de sous-matières pour une colonne du cahier journal
/// (resoudreSousMatieres web) — [] pour MATH/EPS/EST/Anglais/Informatique.
List<String> pedaSuggestionsSousMatieres(String colonneMatiere) {
  final String n = pedaNormFr(colonneMatiere);
  if (n.isEmpty) return const <String>[];
  for (final (String, List<String>, List<String>) e
      in _pedaSousMatieresCatalogue) {
    final bool match = e.$2.any((String c) {
      final String cn = pedaNormFr(c);
      return cn == n || n.contains(cn) || cn.contains(n);
    });
    if (match) return e.$3;
  }
  return const <String>[];
}

/// Normalise la valeur brute de entries.__fichesAPreparer__
/// (normaliserValeurFichesAPreparer web) : true → [{nom:''}], strings → {nom},
/// false/null → [].
List<Map<String, String>> pedaNormaliserFichesAPreparer(dynamic raw) {
  if (raw == null || raw == false) return const <Map<String, String>>[];
  if (raw == true) return <Map<String, String>>[<String, String>{'nom': ''}];
  if (raw is List) {
    return raw
        .map<Map<String, String>?>((dynamic item) {
          if (item is String) {
            return item.trim().isNotEmpty
                ? <String, String>{'nom': item.trim()}
                : null;
          }
          if (item is Map && item['nom'] is String) {
            return <String, String>{'nom': (item['nom'] as String)};
          }
          return null;
        })
        .whereType<Map<String, String>>()
        .toList();
  }
  return const <Map<String, String>>[];
}

// ── MODÈLE MATERNELLE OFFICIEL (maternelle-domaines.ts) ─────────────────────

class _MatSubCol {
  final String label;
  final List<String> aliases;
  const _MatSubCol(this.label, [this.aliases = const <String>[]]);
}

class _MatDomaine {
  final int number;
  final String roman;
  final String headerLabel;
  final List<_MatSubCol> subColumns;
  const _MatDomaine(this.number, this.roman, this.headerLabel, this.subColumns);
}

const List<_MatDomaine> _maternelleDomaines = <_MatDomaine>[
  _MatDomaine(1, 'I', 'DOMAINE I', <_MatSubCol>[
    _MatSubCol('Education pour la santé',
        <String>['education', 'education sante', 'sante', 'hygiene', 'reflexes de sante', 'soin de sante']),
  ]),
  _MatDomaine(2, 'II', 'DOMAINE II', <_MatSubCol>[
    _MatSubCol('Expression corporelle',
        <String>['motricite', 'psychomotricite', 'education psychomotrice', 'expression et motricite corporelle']),
  ]),
  _MatDomaine(3, 'III', 'DOMAINE III', <_MatSubCol>[
    _MatSubCol('Pré lecture', <String>['prelecture', 'lecture', 'preparation a la lecture']),
    _MatSubCol('Pré écriture', <String>['preecriture', 'ecriture', 'graphisme', 'preparation a l ecriture']),
    _MatSubCol('Pré mathématiques', <String>['premathematiques', 'mathematiques', 'maths', 'math', 'calcul', 'pre mathematique']),
    _MatSubCol('Observations', <String>['observation', 'eveil scientifique', 'eveil', 'decouverte du monde', 'observation du milieu']),
    _MatSubCol('Education sensorielle', <String>['education sensoriele', 'activites sensorielles']),
    _MatSubCol('Travaux manuels', <String>['travaux manuel', 'travail manuel']),
  ]),
  _MatDomaine(4, 'IV', 'DOMAINE IV', <_MatSubCol>[
    _MatSubCol('Expression émotionnelle',
        <String>['education emotionnelle', 'sante emotionnelle', 'expression des emotions']),
    _MatSubCol('Expression plastique',
        <String>['arts plastiques', 'art plastique', 'dessin', 'activites plastiques']),
  ]),
  _MatDomaine(5, 'V', 'DOMAINE V', <_MatSubCol>[
    _MatSubCol('Communication orale', <String>['langage', 'langage et communication', 'communication', 'oral']),
    _MatSubCol('Conte', <String>['contes', 'lecture de conte']),
    _MatSubCol('Poésie chant comptine',
        <String>['poesie', 'chant', 'comptine', 'poesie et chant', 'chant et poesie', 'poesie chant', 'chant comptine']),
    _MatSubCol('Activités libres', <String>['activite libre', 'jeu libre', 'jeux libres', 'activites libre']),
  ]),
];

/// Clé réservée du backend pour la colonne « Observations » du DOMAINE III.
const String _maternelleObsKey = 'obs_dom';

/// Résolution matière → domaine officiel (resolveDomaineForMatiere web).
({int number, String roman, String columnLabel})? pedaResolveDomaineForMatiere(
    String? matiereName) {
  final String n = pedaNormFr(matiereName ?? '');
  if (n.isEmpty) return null;
  // 1) Correspondance exacte.
  for (final _MatDomaine d in _maternelleDomaines) {
    for (final _MatSubCol sc in d.subColumns) {
      final List<String> cands = <String>[sc.label, ...sc.aliases]
          .map(pedaNormFr)
          .toList();
      if (cands.contains(n)) {
        return (number: d.number, roman: d.roman, columnLabel: sc.label);
      }
    }
  }
  // 2) Correspondance par inclusion — la plus longue d'abord.
  ({int number, String roman, String columnLabel, int len})? best;
  for (final _MatDomaine d in _maternelleDomaines) {
    for (final _MatSubCol sc in d.subColumns) {
      for (final String c
          in <String>[sc.label, ...sc.aliases].map(pedaNormFr).toList()) {
        if (c.isEmpty) continue;
        final bool matched = n == c || n.contains(c) || c.contains(n);
        if (matched && (best == null || c.length > best.len)) {
          best =
              (number: d.number, roman: d.roman, columnLabel: sc.label, len: c.length);
        }
      }
    }
  }
  if (best != null) {
    return (
      number: best.number,
      roman: best.roman,
      columnLabel: best.columnLabel,
    );
  }
  return null;
}

/// Type de fiche maternelle pour une matière (resolveFicheTypeForMatiere web) :
/// domaine 2 → DOMAINE_2 ; domaines 1/3/4/5 → DOMAINE_n (numéro auto).
String? pedaMaternelleSheetTypeFor(String? matiereName) {
  final match = pedaResolveDomaineForMatiere(matiereName);
  if (match == null) return null;
  return 'DOMAINE_${match.number}';
}

class PedagogyJournalContainer extends ConsumerStatefulWidget {
  const PedagogyJournalContainer({
    super.key,
    required this.api,
    required this.profile,
    required this.reload,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final VoidCallback reload;

  @override
  ConsumerState<PedagogyJournalContainer> createState() =>
      _PedagogyJournalContainerState();
}

class _PedagogyJournalContainerState extends ConsumerState<PedagogyJournalContainer> {
  bool _loading = true;
  bool _busy = false;
  String _subTab = 'journal';
  List<PedaMyClass> _classes = const <PedaMyClass>[];
  String? _classId;
  DateTime _weekStart = _mondayOf(DateTime.now());
  Map<String, dynamic>? _journal;
  Map<String, dynamic>? _fichesInfo;
  List<Map<String, dynamic>> _subjectsAvail = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _tasks = const <Map<String, dynamic>>[];
  final Map<String, String> _cellContent = <String, String>{};
  // ⭐ 2026-12-15 — ZONES ENRICHIES : HTML BRUT conservé pour l'APERÇU riche
  //    (gras/souligné/puces/tableaux via PedaHtmlText — miroir du
  //    dangerouslySetInnerHTML web) pendant que _cellContent reste le TEXTE
  //    éditable avec marqueurs légers (**…**, *…*, ^{}…, |…|).
  final Map<String, String> _cellHtml = <String, String>{};
  final TextEditingController _obsCtrl = TextEditingController();
  // ⭐ 2026-12-15 — Zone droite du pied maternelle (entries.__footerRight__,
  //    miroir CahierJournalMaternelleGrid l.356-415) + état « fiches à
  //    préparer » (entries.__fichesAPreparer__ — sous-matières par cellule).
  final TextEditingController _footerRightCtrl = TextEditingController();
  final Map<String, dynamic> _fichesAPreparer = <String, dynamic>{};
  String? _journalId;
  String? _signature;

  // ⭐ 2026-12-15 — AUTOSAVE 10 s (useAutoSave web l.443-519) : PUT silencieux
  //    ?source=autosave si l'état a changé ; indicateur « Enregistré à HH:MM ».
  Timer? _autosaveTimer;
  String _autosaveSnapshot = '';
  DateTime? _lastSavedAt;

  static DateTime _mondayOf(DateTime d) =>
      DateTime(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1));

  // ⭐ 2026-12-15 — copies brutes des entries (clés réservées web incluses :
  //    __fichesAPreparer__, __footerRight__, directorObservation par jour)
  //    renvoyées INTACTES au save — jamais d'écrasement des données web.
  final Map<String, dynamic> _entriesRaw = <String, dynamic>{};
  static const List<String> _days = <String>['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi'];
  static const List<String> _dayLabels = <String>['LUNDI', 'MARDI', 'MERCREDI', 'JEUDI', 'VENDREDI'];

  @override
  void initState() {
    super.initState();
    _load();
    // ⭐ AUTOSAVE 10 s — miroir useAutoSave web (intervalMs 10_000) : PUT
    //    silencieux si l'état a changé, désactivé si verrouillé.
    _autosaveTimer = Timer.periodic(const Duration(seconds: 10), (_) => _autosaveTick());
  }

  @override
  void dispose() {
    _obsCtrl.dispose();
    _footerRightCtrl.dispose();
    _autosaveTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      // ⭐ Parité web : teacherId du PROFIL prioritaire (User.id ≠ Teacher.id).
      final String? userId = widget.profile?.teacherId ?? pedaUserId(ref);
      if (yearId == null || userId == null) {
        setState(() => _loading = false);
        return;
      }
      final List<PedaMyClass> classes = await widget.api
          .getRaw('/pedagogy-space/my-classes',
              <String, dynamic>{'teacherId': userId, 'academicYearId': yearId})
          .then((dynamic d) => (d is List
              ? d.whereType<Map<String, dynamic>>().map(PedaMyClass.fromJson).toList()
              : const <PedaMyClass>[]));
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _classId ??= classes.isNotEmpty ? classes.first.classId : null;
        _loading = false;
      });
      if (_classId != null) await _loadJournal();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  PedaMyClass? get _currentClass =>
      _classes.where((PedaMyClass c) => (c.classId ?? c.id) == _classId).firstOrNull;

  /// Classe maternelle (niveau du journal ou de la classe) — grille officielle
  /// par domaines (web isMaternelleClass l.680-691).
  bool get _isMaternelleView =>
      '${_journal?['schoolLevelCode'] ?? ''}'.toUpperCase().contains('MATERN') ||
      '${_journal?['schoolLevelName'] ?? ''}'.toLowerCase() == 'maternelle' ||
      (_currentClass?.className ?? '').toUpperCase().contains('MAT');

  String get _weekIso => _weekStart.toIso8601String().substring(0, 10);

  /// Charge (ou crée) le cahier journal de la semaine + stats fiches.
  Future<void> _loadJournal() async {
    final String? yearId = pedaAcademicYearId(ref);
    if (_currentClass == null || yearId == null) return;
    setState(() => _busy = true);
    try {
      final Map<String, dynamic>? j = await widget.api.getOrCreateCahierJournal(
        <String, dynamic>{
          'academicYearId': yearId,
          'teacherId': widget.profile?.teacherId ?? pedaUserId(ref),
          'classId': _classId,
          'weekStartDate': _weekIso,
          'className': _currentClass!.className,
        },
      );
      final Map<String, dynamic>? info = j?['id'] != null
          ? await widget.api.cahierJournalFiches(j!['id'].toString())
          : null;
      final List<Map<String, dynamic>> subjects = await widget.api
          .availableSubjects(yearId, _classId!, widget.profile?.teacherId ?? pedaUserId(ref));
      final Map<String, dynamic>? tasks = j?['id'] != null
          ? await widget.api.cahierJournalTasks(j!['id'].toString())
          : null;
      final Map<String, dynamic>? sig = await widget.api
          .teacherSignature(pedaUserId(ref) ?? '');
      if (!mounted) return;
      setState(() {
        _journal = j;
        _journalId = j?['id']?.toString();
        _fichesInfo = info;
        _subjectsAvail = subjects;
        _tasks = tasks?['tasks'] is List
            ? (tasks!['tasks'] as List).whereType<Map<String, dynamic>>().toList()
            : const <Map<String, dynamic>>[];
        _signature = sig?['signatureDataUrl']?.toString() ??
            sig?['signatureUrl']?.toString();
        _obsCtrl.text = j?['observations']?.toString() ?? '';
        // ⭐ 2026-12-15 — FORME WEB STRICTE des entries (JSONB imbriqué
        //    {jour: {colonne: html}} — CahierJournalTab l.477-492) :
        //    • lecture NESTED : entries[day][columnKey] ;
        //    • contenu HTML (RichTextEditor web) → texte propre
        //      (pedaHtmlToPlain) — FIN des « balises et écritures bizarres » ;
        //    • clés réservées (__fichesAPreparer__, __footerRight__…)
        //      PRÉSERVÉES dans _entriesRaw et renvoyées telles quelles au
        //      save — l'ancien save écrasait les fiches à préparer et les
        //      observations du directeur du web !
        final Map<String, dynamic> raw = j?['entries'] is Map<String, dynamic>
            ? Map<String, dynamic>.from(j!['entries'] as Map<String, dynamic>)
            : <String, dynamic>{};
        _entriesRaw
          ..clear()
          ..addAll(raw);
        _cellContent
          ..clear();
        for (final MapEntry<String, dynamic> day in raw.entries) {
          if (day.key.startsWith('__') || day.value is! Map<String, dynamic>) {
            continue;
          }
          final Map<String, dynamic> dayMap =
              day.value as Map<String, dynamic>;
          for (final MapEntry<String, dynamic> col in dayMap.entries) {
            _cellHtml['${day.key}|${col.key}'] = col.value?.toString() ?? '';
            _cellContent['${day.key}|${col.key}'] =
                pedaHtmlToPlain(col.value?.toString() ?? '');
          }
        }
        _footerRightCtrl.text =
            raw['__footerRight__']?.toString() ?? '';
        // ⭐ Sous-matières « fiches à préparer » (entries.__fichesAPreparer__ —
        //    {jour: {colonne: [{nom}]}}), format booléen/strings normalisé.
        _fichesAPreparer
          ..clear();
        final dynamic fap = raw['__fichesAPreparer__'];
        if (fap is Map) {
          fap.forEach((dynamic day, dynamic cols) {
            if (cols is Map) {
              cols.forEach((dynamic col, dynamic list) {
                final List<Map<String, String>> rows =
                    pedaNormaliserFichesAPreparer(list);
                if (rows.isNotEmpty) {
                  (_fichesAPreparer[day.toString()] ??=
                          <String, dynamic>{})[col.toString()] = rows;
                }
              });
            }
          });
        }
        // ⭐ Baseline autosave : ne rien écrire tant que rien n'a changé.
        _autosaveSnapshot = jsonEncode(_autosaveState());
        _busy = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        pedaToast(context, '$e', error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement du cahier journal…');
    }
    if (_classes.isEmpty) {
      return const PedaEmptyState(
        message: 'Aucune classe assignée — Pour préparer le cahier journal et '
            'les fiches pédagogiques, enregistrez d\u2019abord vos classes.',
        icon: Icons.class_outlined,
      );
    }
    final String status = _journal?['status']?.toString() ?? 'DRAFT';
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: PedaSubTabBar(
            tabs: <(String, String)>[
              ('journal', 'Cahier Journal'),
              ('fiches', 'Fiches Pédagogiques${_missingFiches > 0 ? ' ($_missingFiches)' : ''}'),
              ('catalogue', 'Catalogue'),
            ],
            active: _subTab,
            onSelect: (String id) => setState(() => _subTab = id),
          ),
        ),
        Expanded(child: _content(status)),
      ],
    );
  }

  int get _missingFiches {
    final dynamic stats = _fichesInfo?['stats'];
    if (stats is Map<String, dynamic>) {
      return (stats['totalFichesManquantes'] as num?)?.toInt() ?? 0;
    }
    return 0;
  }

  Widget _content(String status) {
    switch (_subTab) {
      case 'journal':
        return _journalView(status);
      case 'fiches':
        return PedagogyFichesTab(
          api: widget.api,
          profile: widget.profile,
          journalId: _journalId,
          fichesInfo: _fichesInfo,
          weekStart: _weekIso,
          initialClassId: _classId,
          classes: _classes,
          subjectsAvail: _subjectsAvail,
          onSaved: _loadJournal,
        );
      case 'catalogue':
        return PedagogyCatalogueTab(api: widget.api);
      default:
        return _journalView(status);
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // CAHIER JOURNAL
  // ═════════════════════════════════════════════════════════════════════════
  Widget _journalView(String status) {
    final bool locked = status == 'SUBMITTED' || status == 'VALIDATED';
    return RefreshIndicator(
      onRefresh: _loadJournal,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ⭐ 2026-12-14 — PANNEAU UNIQUE (retour direction : sélecteurs +
          //    boutons + document dans UNE SEULE carte, parité web).
          PedaPanel(
            title: 'Cahier Journal — ${_currentClass?.className ?? ''}',
            controls: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // ── Barre outils : classe + semaine + statut ──
                Row(
                  children: <Widget>[
                    Expanded(
                      child: PedaDropdown(
                        label: 'Classe',
                        value: _classId,
                        items: _classes
                            .map((PedaMyClass c) =>
                                ((c.classId ?? c.id), '${c.className} (${c.studentsCount} élèves)') as (String, String))
                            .toList(),
                        onChanged: (String? v) async {
                          setState(() => _classId = v);
                          await _loadJournal();
                        },
                      ),
                    ),
                    IconButton(
                      onPressed: () async {
                        setState(() => _weekStart = _weekStart.subtract(const Duration(days: 7)));
                        await _loadJournal();
                      },
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Expanded(
                      child: Center(
                        child: Text(
                          'du ${pedaDate(_weekIso)} au '
                          '${pedaDate(_weekStart.add(const Duration(days: 4)).toIso8601String())}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite700),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () async {
                        setState(() => _weekStart = _weekStart.add(const Duration(days: 7)));
                        await _loadJournal();
                      },
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                    // ⭐ 2026-12-16 — PARITÉ WEB (CahierJournalTab l.1357) :
                    //    bouton « Cette semaine » (retour à la semaine courante).
                    IconButton(
                      onPressed: () async {
                        final DateTime now = DateTime.now();
                        setState(() => _weekStart =
                            now.subtract(Duration(days: now.weekday - 1)));
                        await _loadJournal();
                      },
                      tooltip: 'Cette semaine',
                      icon: const Icon(Icons.calendar_today_outlined,
                          size: 18, color: Color(0xFF2563EB)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    _statusBadge(status),
                    const Spacer(),
                    // ⭐ Indicateur autosave web (AutosaveIndicator) :
                    //    « Enregistré à HH:MM » après save manuel ou auto.
                    if (_lastSavedAt != null)
                      Text(
                        'Enregistré à '
                        '${_lastSavedAt!.hour.toString().padLeft(2, '0')}:'
                        '${_lastSavedAt!.minute.toString().padLeft(2, '0')}',
                        style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF047857)),
                      ),
                  ],
                ),
                if (status == 'REJECTED') ...<Widget>[
                  const SizedBox(height: 8),
                  PedaBanner(
                    text: 'Motif du rejet : ${_journal?['rejectionReason'] ?? _journal?['directorObservation'] ?? '—'}',
                    bg: const Color(0xFFFFF1F2),
                    fg: const Color(0xFF9F1239),
                    icon: Icons.warning_amber_outlined,
                  ),
                ],
                if (locked) ...<Widget>[
                  const SizedBox(height: 8),
                  PedaBanner(
                    text: 'Ce cahier journal est verrouillé (statut : $status).',
                    bg: const Color(0xFFF1F5F9),
                    fg: const Color(0xFF64748B),
                    icon: Icons.lock_outline_rounded,
                  ),
                ],
                const SizedBox(height: 10),

                // ── Actions ──
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: <Widget>[
                    PedaButton(
                      label: 'Enregistrer',
                      icon: Icons.save_outlined,
                      small: true,
                      busy: _busy,
                      onPressed: locked ? null : () => _saveJournal(context),
                    ),
                    PedaButton(
                      label: 'Soumettre',
                      icon: Icons.send_outlined,
                      small: true,
                      bg: const Color(0xFF0E9F6E),
                      busy: _busy,
                      // ⭐ Verrou web (CahierJournalTab l.1387) : Soumettre
                      //    UNIQUEMENT depuis le statut DRAFT.
                      onPressed:
                          status == 'DRAFT' ? () => _submitModal(context) : null,
                    ),
                    PedaButton(
                      label: 'Export PDF',
                      icon: Icons.picture_as_pdf_outlined,
                      small: true,
                      bg: const Color(0xFFDC2626),
                      onPressed: () => _pdf(context),
                    ),
                  ],
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[

          // ── Document : grille matières × jours ──
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'CAHIER JOURNAL — ${_currentClass?.className ?? ''}',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.6,
                      color: HelmPalette.graphite900),
                ),
                Text(
                  'Nom de la classe : ${_currentClass?.className ?? '—'} — '
                  'Effectif : ${_currentClass?.studentsCount ?? 0} élèves '
                  '(${_currentClass?.boys ?? 0} G, ${_currentClass?.girls ?? 0} F)',
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF334155)),
                ),
                const SizedBox(height: 2),
                Text(
                  'Semaine du ${pedaDate(_weekIso)} au '
                  '${pedaDate(_weekStart.add(const Duration(days: 4)).toIso8601String())}',
                  style: const TextStyle(
                      fontSize: 10, color: HelmPalette.graphite500),
                ),
                // ⭐ 2026-12-16 — PARITÉ WEB (CahierJournalTab l.1443) :
                //    « Année académique {label} » dans l'en-tête du document.
                if (pedaAcademicYearLabel(ref).isNotEmpty)
                  Text(
                    'Année académique ${pedaAcademicYearLabel(ref)}',
                    style: const TextStyle(
                        fontSize: 10, color: HelmPalette.graphite500),
                  ),
                const SizedBox(height: 10),
                if (_subjectsAvail.isEmpty && !_isMaternelleView)
                  const PedaEmptyState(
                    message: 'Aucune matière configurée pour cette classe.',
                    icon: Icons.menu_book_outlined,
                  )
                else
                  _journalGrid(locked),
                const SizedBox(height: 12),

                // ── Observations générales (primaire — la maternelle a ses
                //    DEUX zones de pied de page dans la grille officielle) ──
                if (!_isMaternelleView) ...<Widget>[
                  Text(
                    status == 'VALIDATED' || status == 'REJECTED'
                        ? 'Observation générale du Directeur'
                        : 'Observations générales de la semaine',
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: status == 'VALIDATED' || status == 'REJECTED'
                            ? const Color(0xFF9F1239)
                            : HelmPalette.graphite500),
                  ),
                  const SizedBox(height: 5),
                  TextFormField(
                    controller: _obsCtrl,
                    maxLines: 3,
                    enabled: !locked,
                    style: const TextStyle(fontSize: 11.5),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Observations générales de la semaine…',
                      fillColor: const Color(0xFFF8FAFC),
                      filled: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide:
                              BorderSide(color: HelmPalette.borderLight)),
                    ),
                  ),
                ],

                // ── Signatures ──
                const SizedBox(height: 12),
                _signatureRow(status),
              ],
            ),
          ),
                const SizedBox(height: 12),

                // ── Bloc « Fiches à préparer » ──
                _fichesToPrepareBlock(),

                // ── Travaux & Suivi de la semaine ──
                _tasksBlock(context, locked),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBadge(String status) {
    const Map<String, (String, Color, Color)> m = <String, (String, Color, Color)>{
      'DRAFT': ('Brouillon', Color(0xFFF1F5F9), Color(0xFF64748B)),
      'SUBMITTED': ('Soumis', Color(0xFFDBEAFE), HelmPalette.navy800),
      'VALIDATED': ('Validé', Color(0xFFDCFCE7), Color(0xFF166534)),
      'REJECTED': ('Rejeté', Color(0xFFFFF1F2), Color(0xFF9F1239)),
    };
    final (String label, Color bg, Color fg) =
        m[status] ?? (status, const Color(0xFFF1F5F9), const Color(0xFF64748B));
    return PedaStatusBadge(label: label, bg: bg, fg: fg);
  }

  // ⭐ 2026-12-15 — GRILLE WEB STRICTE (CahierJournalTab l.572-655 + 1468-1610)
  //    : JOURS en LIGNES (Lundi→Vendredi avec dates), COLONNES = matières
  //    dynamiques GROUPÉES (Français / Éducation sociale / Éducation
  //    artistique + matières isolées), réparties en 2 pages RECTO/VERSO
  //    (moitié/moitié), + colonne OBSERVATIONS ; badge « Fiche à préparer »
  //    par cellule et observation du DIRECTEUR en rouge sous chaque jour.
  //    (L'ancienne grille matière-en-ligne était une simplification.)
  static const List<(String, List<String>)> _subjectGroups = <(String, List<String>)>[
    (
      'Français',
      <String>[
        'Dictée', 'Grammaire', 'Exercices structuraux', 'Conjugaison',
        'Communication orale', 'Orthographe', 'Lecture', 'Vocabulaire',
        'Expression écrite', 'Graphisme', 'Écriture', 'Combinatoire',
        'Dictee', 'Exercices Structuraux', 'Communication Orale',
        'Expression Ecrite', 'Conte', 'Récitation',
      ],
    ),
    (
      'Éducation sociale',
      <String>['Morale', 'Civisme', 'Histoire', 'Géographie', 'Geographie',
        'Education sociale', 'Éducation sociale'],
    ),
    (
      'Éducation artistique',
      <String>[
        'Chant', 'Poésie', 'Dessin', 'Compte', 'Couture', 'Atelier',
        'Art dramatique', 'Éducation artistique plastique',
        'Éducation artistique vivante', 'Education artistique plastique',
        'Education artistique vivante', 'Poesie',
        'Éducation Artistique (EA) Plastique', 'Éducation Artistique (EA) Vivant',
        'Education Artistique (EA) Plastique', 'Education Artistique (EA) Vivant',
        'Éducation artistique plastique (EA)', 'Éducation artistique vivante (EA)',
        'Éducation artistique vivant', 'Education artistique vivant',
      ],
    ),
  ];

  /// Normalisation web (l.610-617) : minuscules + accents retirés +
  /// parenthèses retirées + espaces compactés.
  static String _normalizeSubject(String s) {
    String out = s.toLowerCase();
    final StringBuffer b = StringBuffer();
    // NFD approximatif : retire les diacritiques courants FR.
    const Map<String, String> accents = <String, String>{
      'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'à': 'a', 'â': 'a', 'ä': 'a',
      'ù': 'u', 'û': 'u', 'ü': 'u', 'î': 'i', 'ï': 'i', 'ô': 'o', 'ö': 'o',
      'ç': 'c', 'ÿ': 'y', 'æ': 'ae', 'œ': 'oe',
    };
    for (final int rune in out.runes) {
      final String ch = String.fromCharCode(rune);
      b.write(accents[ch] ?? ch);
    }
    out = b.toString();
    out = out.replaceAll(RegExp(r'\([^)]*\)'), ' ');
    out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
    return out;
  }

  /// Colonnes groupées (web groupedColumns l.625-650).
  List<(String, List<Map<String, dynamic>>)> get _groupedColumns {
    final List<(String, List<Map<String, dynamic>>)> cols =
        <(String, List<Map<String, dynamic>>)>[];
    final Set<String> used = <String>{};
    for (final (String, List<String>) g in _subjectGroups) {
      final List<Map<String, dynamic>> match = <Map<String, dynamic>>[];
      for (final Map<String, dynamic> s in _subjectsAvail) {
        final String n =
            s['subjectName']?.toString() ?? s['name']?.toString() ?? '';
        if (n.isEmpty) continue;
        final String norm = _normalizeSubject(n);
        if (g.$2.any((String m) => _normalizeSubject(m) == norm)) {
          match.add(s);
          used.add('${s['subjectId'] ?? n}');
        }
      }
      if (match.isNotEmpty) cols.add((g.$1, match));
    }
    for (final Map<String, dynamic> s in _subjectsAvail) {
      final String n =
          s['subjectName']?.toString() ?? s['name']?.toString() ?? '';
      if (n.isEmpty) continue;
      if (!used.contains('${s['subjectId'] ?? n}')) {
        cols.add((n, <Map<String, dynamic>>[s]));
      }
    }
    return cols;
  }

  List<(String, List<Map<String, dynamic>>)> get _rectoColumns {
    final List<(String, List<Map<String, dynamic>>)> all = _groupedColumns;
    final int half = (all.length + 1) ~/ 2; // Math.ceil — web l.653
    return all.sublist(0, half);
  }

  List<(String, List<Map<String, dynamic>>)> get _versoColumns {
    final List<(String, List<Map<String, dynamic>>)> all = _groupedColumns;
    final int half = (all.length + 1) ~/ 2;
    return all.sublist(half);
  }

  Widget _journalGrid(bool locked) {
    final bool isMaternelle =
        '${_journal?['schoolLevelCode'] ?? ''}'.toUpperCase().contains('MATERN') ||
            (_currentClass?.className ?? '').toUpperCase().contains('MAT');
    if (isMaternelle) {
      // ⭐ 2026-12-15 — GRILLE MATERNELLE OFFICIELLE (CahierJournalMaternelleGrid
      //    + maternelle-domaines.ts) : colonnes FIXES du modèle ministériel
      //    (DOMAINE I → V), liaison dynamique des matières paramétrées, clé
      //    obs_dom, footers Observations gauche/droite, toggle « Fiche à
      //    préparer » manuel par activité.
      return _maternelleGrid(locked);
    }
    return Column(
      children: <Widget>[
        _journalPageTable(_rectoColumns, 'Page 1 — Recto', locked, isMaternelle),
        if (_versoColumns.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          _journalPageTable(_versoColumns, 'Page 2 — Verso', locked, isMaternelle),
        ],
      ],
    );
  }

  static const double _kDayColW = 92;
  static const double _kSubjectColW = 150;
  static const double _kObsColW = 150;

  Widget _journalPageTable(
      List<(String, List<Map<String, dynamic>>)> cols, String pageLabel,
      bool locked, bool isMaternelle) {
    Widget th(String label, double w, {bool left = false}) => Container(
          width: w,
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
          ),
          alignment: left ? Alignment.centerLeft : Alignment.center,
          child: Text(label, textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF334155))),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(pageLabel.toUpperCase(),
            style: const TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.4,
                color: Color(0xFF64748B))),
        const SizedBox(height: 5),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // En-tête : JOURS | colonnes (groupe + sous-libellés) | OBSERVATIONS
              // ⭐ 2026-12-18 — IntrinsicHeight + stretch : toutes les cellules
              //    d'une même ligne ont EXACTEMENT la même hauteur (tableau
              //    propre, bordures alignées — même rendu que le <table> web).
              IntrinsicHeight(
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                th('JOURS', _kDayColW),
                for (final (String, List<Map<String, dynamic>>) col in cols)
                  Container(
                    width: _kSubjectColW,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      border:
                          Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
                    ),
                    padding: const EdgeInsets.all(3),
                    alignment: Alignment.center,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: <Widget>[
                      // ⭐ Affichage abrégé web (affichageMatiere) : EST/EPS.
                      Text(pedaAffichageMatiere(col.$1).toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 7.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF334155))),
                      if (col.$2.length > 1)
                        Text(
                          col.$2
                              .map((Map<String, dynamic> s) =>
                                  s['subjectName']?.toString() ??
                                      s['name']?.toString() ?? '')
                              .join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 5.5, color: Color(0xFF94A3B8)),
                        ),
                    ]),
                  ),
                th('OBSERVATIONS', _kObsColW),
              ])),
              // Lignes jours (1 ligne = 1 jour + sa date SOUS le jour —
              // ⭐ 2026-12-18 rendu EXACT du web : « LUNDI » puis 14/12).
              for (int d = 0; d < 5; d++) ...<Widget>[
                IntrinsicHeight(
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                  Container(
                    width: _kDayColW,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      border:
                          Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
                    ),
                    // ⭐ 2026-12-18 — JOUR en premier puis DATE (rendu web) :
                    //    libellé centré gras, date dessous — fini le mélange.
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        Text(_dayLabels[d],
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF334155))),
                        Text(pedaDate(_weekStart
                                .add(Duration(days: d))
                                .toIso8601String()
                                .substring(0, 10)),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 6.5, color: Color(0xFF94A3B8))),
                      ],
                    ),
                  ),
                  for (final (String, List<Map<String, dynamic>>) col in cols)
                    _journalCell(col.$1, d, locked, isMaternelle),
                  _observationsCell(d, locked),
                ])),
                // ⭐ Observation du DIRECTEUR (web l.1553-1559) — bloc rouge.
                if (pedaHtmlToPlain(_entriesRaw[_days[d]]
                            is Map<String, dynamic>
                        ? (((_entriesRaw[_days[d]]
                                as Map<String, dynamic>)['directorObservation'] ??
                                '')
                                .toString())
                            : '')
                        .trim()
                        .isNotEmpty)
                  Container(
                    width: _kDayColW +
                        cols.length * _kSubjectColW +
                        _kObsColW,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Observation du Directeur',
                            style: TextStyle(
                                fontSize: 7,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFFDC2626))),
                        Text(
                          pedaHtmlToPlain(((_entriesRaw[_days[d]]
                                      as Map<String, dynamic>)['directorObservation'] ??
                                  '')
                              .toString()),
                          style: const TextStyle(
                              fontSize: 7.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF7F1D1D)),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Colonne OBSERVATIONS d'un jour (web l.1544-1559).
  Widget _observationsCell(int dayIdx, bool locked) {
    final String key = '${_days[dayIdx]}|observations';
    final String text = _cellContent[key] ?? '';
    return Container(
      width: _kObsColW,
      height: 96,
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
      ),
      child: InkWell(
        onTap: locked
            ? null
            : () => _editCell(context, key, 'Observations', dayIdx),
        child: Padding(
          padding: const EdgeInsets.all(4),
          // ⭐ APERÇU RICHE — HTML web réel si disponible, sinon conversion
          //    des marqueurs mobiles (gras/souligné/puces) — miroir du web.
          child: PedaHtmlText(
            html: (_cellHtml[key] != null && _cellHtml[key]!.isNotEmpty)
                ? _cellHtml[key]!
                : pedaPlainToHtmlRich(text),
            fontSize: 7.5,
            weight: FontWeight.w600,
            maxLines: 6,
            color: text.isEmpty
                ? const Color(0xFFCBD5E1)
                : HelmPalette.graphite700,
          ),
        ),
      ),
    );
  }

  /// Cellule journal — contenu de séance + BARRE SOUS-MATIÈRES « fiches à
  /// préparer » (largeur fixe, JOURS en lignes — parité web).
  Widget _journalCell(String subj, int dayIdx, bool locked, bool isMaternelle) {
    // ⭐ Les entrées web sont indexées par jour MINUSULE + clé de colonne
    //    (nom du groupe ou nom de matière) — même clé en écriture.
    final String key = '${_days[dayIdx]}|$subj';
    final String text = _cellContent[key] ?? '';
    return Container(
      width: _kSubjectColW,
      height: 96,
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
      ),
      child: Column(
        children: <Widget>[
          Expanded(
            child: InkWell(
              onTap: locked ? null : () => _editCell(context, key, subj, dayIdx),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  // ⭐ APERÇU RICHE — HTML web réel si disponible, sinon
                  //    conversion des marqueurs mobiles (miroir du
                  //    dangerouslySetInnerHTML web, CahierJournalTab l.2593).
                  child: PedaHtmlText(
                    html: (_cellHtml[key] != null && _cellHtml[key]!.isNotEmpty)
                        ? _cellHtml[key]!
                        : pedaPlainToHtmlRich(text),
                    fontSize: 7.5,
                    weight: FontWeight.w600,
                    maxLines: 5,
                    color: text.isEmpty
                        ? const Color(0xFFCBD5E1)
                        : HelmPalette.graphite700,
                  ),
                ),
              ),
            ),
          ),
          if (!isMaternelle)
            _sousMatieresBar(subj, _dayLabels[dayIdx], _days[dayIdx], locked),
        ],
      ),
    );
  }

  /// Statut de la fiche d'une (jour × matière × sous-matière) depuis les
  /// stats backend (getFicheStatut web l.822-839) : null = à préparer,
  /// 'DRAFT'/'SUBMITTED' = préparée, 'VALIDATED' = validée.
  String? _ficheStatutFor(String day, String matiere, String nom) {
    final dynamic mp = _fichesInfo?['matieresPlanifiees'];
    if (mp is! Map<String, dynamic>) return null;
    final String dl = day.toLowerCase();
    final dynamic dayInfo = mp[day] ?? mp[dl] ?? mp['${dl[0].toUpperCase()}${dl.substring(1)}'];
    if (dayInfo is! List) return null;
    for (final Map<String, dynamic> m
        in dayInfo.whereType<Map<String, dynamic>>()) {
      if ((m['matiere']?.toString() ?? '') != matiere) continue;
      // 1) Statut porté par la sous-matière correspondante.
      final dynamic sous = m['sousMatieres'];
      if (sous is List) {
        for (final Map<String, dynamic> sm
            in sous.whereType<Map<String, dynamic>>()) {
          final String sn = sm['nom']?.toString() ?? '';
          if (sn == nom || (sn.isEmpty && nom.isEmpty)) {
            if (sm['ficheId'] != null) {
              return sm['ficheStatut']?.toString() ??
                  (sm['fichePreparede'] == true ? 'DRAFT' : null);
            }
            return null;
          }
        }
      }
      // 2) Fiche de la matière (sous-matière vide → nom vide).
      if (nom.isEmpty && m['ficheId'] != null) {
        return m['fichePreparede'] == true ? 'DRAFT' : null;
      }
    }
    return null;
  }

  /// ⭐ 2026-12-15 — BARRE SOUS-MATIÈRES DE CELLULE — miroir EXACT du
  ///    SousMatieresFichesBar web (CahierJournalTab l.194-369) : chips ambre
  ///    (à préparer) / vert clair (préparée) / vert plein + ✓ (validée), X de
  ///    retrait, « + » d'ajout, compteur « N fiche(s) ✓ », barre verte quand
  ///    tout est préparé, formulaire inline avec suggestions du catalogue,
  ///    marquage EN UN CLIC pour MATH/EPS/EST (fiche sans sous-matière).
  Widget _sousMatieresBar(
      String matiere, String dayLabel, String dayKey, bool locked) {
    final Map<String, dynamic> dayMap =
        (_fichesAPreparer[dayKey] as Map<String, dynamic>?) ??
            const <String, dynamic>{};
    final List<Map<String, String>> sous =
        pedaNormaliserFichesAPreparer(dayMap[matiere]);
    final bool ficheSansNom = pedaMatiereFicheSansSousMatiere(matiere);
    final List<String?> statuts = sous
        .map((Map<String, String> sm) =>
            _ficheStatutFor(dayKey, matiere, sm['nom'] ?? ''))
        .toList();
    final bool toutesPreparees =
        sous.isNotEmpty && statuts.every((String? s) => s != null);
    final Color bgSkin =
        toutesPreparees ? const Color(0x4FECFDF5) : const Color(0x4FFFFBEB);

    Widget emptyClosed() {
      final bool direct = ficheSansNom && !locked;
      return InkWell(
        onTap: direct
            ? () => setState(() {
                  (_fichesAPreparer[dayKey] ??= <String, dynamic>{})[matiere] =
                      <Map<String, String>>[<String, String>{'nom': ''}];
                })
            : null,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
          color: bgSkin,
          child: Row(children: <Widget>[
            Icon(Icons.checklist_rounded,
                size: 11,
                color: toutesPreparees
                    ? const Color(0xFF10B981)
                    : const Color(0xFFF59E0B)),
            const SizedBox(width: 3),
            Expanded(
              child: Text(
                direct
                    ? 'Fiche à préparer +'
                    : 'Fiche(s) à préparer — sous-matière +',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 7.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFB45309)),
              ),
            ),
          ]),
        ),
      );
    }

    return GestureDetector(
      onTap: locked ? null : () => _sousMatieresSheet(matiere, dayKey),
      behavior: HitTestBehavior.opaque,
      child: sous.isEmpty
          ? emptyClosed()
          : Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              color: bgSkin,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Wrap(
                    spacing: 3,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Icon(Icons.checklist_rounded,
                          size: 11,
                          color: toutesPreparees
                              ? const Color(0xFF10B981)
                              : const Color(0xFFF59E0B)),
                      for (int i = 0; i < sous.length; i++)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: statuts[i] == 'VALIDATED'
                                ? const Color(0xFF059669)
                                : statuts[i] != null
                                    ? const Color(0xFFD1FAE5)
                                    : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                                color: statuts[i] == 'VALIDATED'
                                    ? const Color(0xFF047857)
                                    : statuts[i] != null
                                        ? const Color(0xFF6EE7B7)
                                        : const Color(0xFFFCD34D)),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                            if (statuts[i] != null)
                              Icon(Icons.check_circle_rounded,
                                  size: 9,
                                  color: statuts[i] == 'VALIDATED'
                                      ? const Color(0xFFA7F3D0)
                                      : const Color(0xFF059669)),
                            const SizedBox(width: 2),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 96),
                              child: Text(
                                sous[i]['nom']!.isEmpty
                                    ? pedaAffichageMatiere(matiere)
                                    : sous[i]['nom']!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 7,
                                    fontWeight: FontWeight.w800,
                                    color: statuts[i] != null
                                        ? (statuts[i] == 'VALIDATED'
                                            ? Colors.white
                                            : const Color(0xFF065F46))
                                        : const Color(0xFF92400E)),
                              ),
                            ),
                          ]),
                        ),
                      Text(
                        '${sous.length} fiche${sous.length > 1 ? 's' : ''}'
                        '${toutesPreparees ? ' ✓' : ''}',
                        style: TextStyle(
                            fontSize: 7,
                            fontWeight: FontWeight.w800,
                            color: toutesPreparees
                                ? const Color(0xFF059669)
                                : const Color(0xFFD97706)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }

  /// Feuille d'édition des sous-matières d'une cellule — ajout avec
  /// suggestions du catalogue (datalist web), retrait, marquage matière.
  Future<void> _sousMatieresSheet(String matiere, String dayKey) async {
    await pedaSheet<void>(
      context,
      title: '${pedaAffichageMatiere(matiere)} — '
          '${_dayLabels[_days.indexOf(dayKey)]}',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) {
          final List<Map<String, String>> sous = pedaNormaliserFichesAPreparer(
              ((_fichesAPreparer[dayKey] as Map<String, dynamic>?) ??
                  const <String, dynamic>{})[matiere]);
          final List<String> suggestions =
              pedaSuggestionsSousMatieres(matiere);
          final bool ficheSansNom = pedaMatiereFicheSansSousMatiere(matiere);
          final TextEditingController ctrl = TextEditingController();
          void add(String nom) {
            final Map<String, dynamic> dayMap =
                (_fichesAPreparer[dayKey] ??= <String, dynamic>{})
                    as Map<String, dynamic>;
            final List<Map<String, String>> list =
                (dayMap[matiere] ??= <Map<String, String>>[])
                    as List<Map<String, String>>;
            list.add(<String, String>{'nom': nom});
            setModal(() {});
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            shrinkWrap: true,
            children: <Widget>[
              Text(
                ficheSansNom
                    ? 'MATH/EPS/EST : tout le contenu figure sur la fiche de '
                        'préparation — marquage possible sans sous-matière.'
                    : 'Chaque sous-matière renseignée = UNE fiche pédagogique '
                        'à préparer pour cette séance.',
                style: const TextStyle(
                    fontSize: 10.5, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 10),
              if (sous.isEmpty)
                const Text('Aucune sous-matière — Fiche à préparer non marquée.',
                    style: TextStyle(
                        fontSize: 11, fontStyle: FontStyle.italic,
                        color: HelmPalette.graphite500))
              else
                ...sous.asMap().entries.map((MapEntry<int, Map<String, String>> e) {
                  final String? st =
                      _ficheStatutFor(dayKey, matiere, e.value['nom'] ?? '');
                  return Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: st == 'VALIDATED'
                          ? const Color(0xFFECFDF5)
                          : st != null
                              ? const Color(0xFFF0FDF4)
                              : const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: st == 'VALIDATED'
                              ? const Color(0xFF6EE7B7)
                              : st != null
                                  ? const Color(0xFFA7F3D0)
                                  : const Color(0xFFFCD34D)),
                    ),
                    child: Row(children: <Widget>[
                      if (st != null)
                        const Icon(Icons.check_circle_rounded,
                            size: 14, color: Color(0xFF059669)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          (e.value['nom'] ?? '').isEmpty
                              ? '${pedaAffichageMatiere(matiere)} (fiche de la matière)'
                              : e.value['nom']!,
                          style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite900),
                        ),
                      ),
                      Text(
                        st == 'VALIDATED'
                            ? 'Fiche VALIDÉE'
                            : st != null
                                ? 'Fiche préparée'
                                : 'À préparer',
                        style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: st == 'VALIDATED'
                                ? const Color(0xFF047857)
                                : st != null
                                    ? const Color(0xFF059669)
                                    : const Color(0xFFB45309)),
                      ),
                      if (st == null)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Retirer cette sous-matière',
                          onPressed: () {
                            sous.removeAt(e.key);
                            final Map<String, dynamic> dayMap =
                                (_fichesAPreparer[dayKey] ??
                                        <String, dynamic>{})
                                    as Map<String, dynamic>;
                            dayMap[matiere] = sous;
                            if (sous.isEmpty) dayMap.remove(matiere);
                            setModal(() {});
                          },
                          icon: const Icon(Icons.close_rounded,
                              size: 16, color: Color(0xFFE11D48)),
                        ),
                    ]),
                  );
                }),
              const SizedBox(height: 10),
              Row(children: <Widget>[
                Expanded(
                  child: PedaField(
                    label: suggestions.isNotEmpty
                        ? 'Sous-matière (ex : ${suggestions.first})…'
                        : 'Sous-matière…',
                    controller: ctrl,
                  ),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Ajouter',
                  small: true,
                  bg: const Color(0xFFF59E0B),
                  onPressed: () {
                    final String nom = ctrl.text.trim();
                    if (nom.isNotEmpty) add(nom);
                  },
                ),
              ]),
              if (suggestions.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: <Widget>[
                    for (final String s in suggestions)
                      InkWell(
                        onTap: () => add(s),
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(999),
                            border:
                                Border.all(color: const Color(0xFFFCD34D)),
                          ),
                          child: Text(s,
                              style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF92400E))),
                        ),
                      ),
                  ],
                ),
              ],
              if (ficheSansNom && sous.isEmpty) ...<Widget>[
                const SizedBox(height: 10),
                PedaButton(
                  label: 'Marquer « Fiche à préparer » sans sous-matière',
                  icon: Icons.checklist_rounded,
                  small: true,
                  bg: const Color(0xFFF59E0B),
                  onPressed: () => add(''),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  PedaButton(
                    label: 'Fermer',
                    small: true,
                    bg: const Color(0xFFF1F5F9),
                    fg: HelmPalette.graphite700,
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
    // Rafraîchit la barre de la cellule après édition des sous-matières.
    if (mounted) setState(() {});
  }

  Future<void> _editCell(BuildContext context, String key, String subj, int dayIdx) async {
    final TextEditingController ctrl =
        TextEditingController(text: _cellContent[key] ?? '');
    await pedaSheet<void>(
      context,
      title: '$subj — ${_dayLabels[dayIdx]}',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          shrinkWrap: true,
          children: <Widget>[
            // ⭐ 2026-12-15 — ZONE ENRICHIE (miroir du RichTextEditor web) :
            //    barre d'insertions Titre souligné / Gras / exposant / indice /
            //    listes / Tableau / Symboles mathématiques.
            PedaRichField(
              label: 'Séance de la journée',
              controller: ctrl,
              minLines: 5,
              maxLines: 14,
              hint: 'Contenu / activités de la séance…',
            ),
          ],
        ),
      ),
      actions: (ctx) => Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          PedaButton(
            label: 'Annuler',
            small: true,
            bg: const Color(0xFFF1F5F9),
            fg: HelmPalette.graphite700,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          const SizedBox(width: 8),
          PedaButton(
            label: 'OK',
            onPressed: () {
              setState(() {
                _cellContent[key] = ctrl.text.trim();
                _cellHtml[key] = pedaPlainToHtmlRich(ctrl.text.trim());
                // ⭐ AUTO-MARQUAGE web (l.1191-1214) : MATH/EPS/EST —
                //    dès que la cellule est REMPLIE, la séance est
                //    automatiquement « fiche à préparer » (sans nom),
                //    sauf si l'enseignant a déjà marqué des fiches.
                if (pedaMatiereFicheSansSousMatiere(subj) &&
                    ctrl.text.trim().isNotEmpty) {
                  final Map<String, dynamic> dayMap =
                      (_fichesAPreparer[_days[dayIdx]] ??=
                          <String, dynamic>{}) as Map<String, dynamic>;
                  final List<Map<String, String>> existing =
                      pedaNormaliserFichesAPreparer(dayMap[subj]);
                  if (existing.isEmpty) {
                    dayMap[subj] = <Map<String, String>>[
                      <String, String>{'nom': ''}
                    ];
                  }
                }
              });
              Navigator.of(ctx).pop();
            },
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // ⭐ GRILLE MATERNELLE OFFICIELLE — miroir CahierJournalMaternelleGrid +
  //    maternelle-domaines.ts : colonnes FIXES du modèle ministériel
  //    ( reproduction EXACTE même sans matière paramétrée — jamais de
  //    colonne « autre matière »), liaison dynamique des matières
  //    paramétrées (badge vert ↳), clé obs_dom pour la colonne Observations,
  //    toggle « Fiche à préparer » manuel par activité, observation du
  //    directeur par jour en rouge, pieds de page Observations G/D.
  // ═════════════════════════════════════════════════════════════════════════

  /// Liaison matières paramétrées → colonnes fixes du modèle
  /// (bindDynamicSubjectsToColumns web) : Map<columnLabel, [subjectNames]>.
  Map<String, List<String>> get _maternelleBinding {
    final Map<String, List<String>> binding = <String, List<String>>{};
    for (final Map<String, dynamic> s in _subjectsAvail) {
      final String n =
          s['subjectName']?.toString() ?? s['name']?.toString() ?? '';
      if (n.isEmpty) continue;
      final match = pedaResolveDomaineForMatiere(n);
      if (match == null) continue; // hors domaines → ignorée (aucune colonne créée)
      (binding[match.columnLabel] ??= <String>[]).add(n);
    }
    return binding;
  }

  /// Clés d'entrées d'une colonne (buildMaternelleEntryKeyResolver web) :
  /// Observations → obs_dom ; liée → [matières liées..., libellé] ; sinon
  /// [libellé du modèle].
  List<String> _maternelleKeys(String columnLabel) {
    if (columnLabel == 'Observations') return <String>[_maternelleObsKey];
    final List<String> bound = _maternelleBinding[columnLabel] ?? const <String>[];
    if (bound.isNotEmpty) return <String>[...bound, columnLabel];
    return <String>[columnLabel];
  }

  /// Première clé d'ÉCRITURE d'une colonne (matière liée principale d'abord —
  /// compatibilité backend matières planifiées / fiches par subjectId).
  String _maternelleWriteKey(String columnLabel) =>
      _maternelleKeys(columnLabel).first;

  /// Valeur LUE avec repli (readEntry web) : première clé non vide.
  String _maternelleRead(String columnLabel, int dayIdx) {
    for (final String k in _maternelleKeys(columnLabel)) {
      final String v = _cellContent['${_days[dayIdx]}|$k'] ?? '';
      if (v.trim().isNotEmpty) return v;
    }
    return '';
  }

  Widget _maternelleGrid(bool locked) {
    final List<(String, List<_MatSubCol>)> pages =
        <(String, List<_MatSubCol>)>[
      (
        'Page 1 — Recto',
        <_MatSubCol>[
          _maternelleDomaines[0].subColumns[0], // Education pour la santé
          _maternelleDomaines[1].subColumns[0], // Expression corporelle
          _maternelleDomaines[2].subColumns[0], // Pré lecture
          _maternelleDomaines[2].subColumns[1], // Pré écriture
          _maternelleDomaines[2].subColumns[2], // Pré mathématiques
          _maternelleDomaines[2].subColumns[3], // Observations
        ],
      ),
      (
        'Page 2 — Verso',
        <_MatSubCol>[
          _maternelleDomaines[2].subColumns[4], // Education sensorielle
          _maternelleDomaines[2].subColumns[5], // Travaux manuels
          _maternelleDomaines[3].subColumns[0], // Expression émotionnelle
          _maternelleDomaines[3].subColumns[1], // Expression plastique
          _maternelleDomaines[4].subColumns[0], // Communication orale
          _maternelleDomaines[4].subColumns[1], // Conte
          _maternelleDomaines[4].subColumns[2], // Poésie chant comptine
          _maternelleDomaines[4].subColumns[3], // Activités libres
        ],
      ),
    ];
    Widget page(String label, List<_MatSubCol> cols) {
      Widget th(String label, double w, {bool left = false}) => Container(
            width: w,
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
            ),
            alignment: left ? Alignment.centerLeft : Alignment.center,
            child: Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF334155))),
          );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label.toUpperCase(),
              style: const TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.4,
                  color: Color(0xFF64748B))),
          const SizedBox(height: 5),
                    ZoomableTable(  // ⭐ pinch-zoom
            child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                IntrinsicHeight(
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                  // ⭐ 2026-12-18 — en-tête « JOURS » (parité web ; avant :
                  //    « DATE » ce qui mélangeait date et jours).
                  th('JOURS', _kDayColW),
                  for (final _MatSubCol sc in cols)
                    Container(
                      width: _kSubjectColW,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        border: Border.all(
                            color: const Color(0xFFCBD5E1), width: 0.6),
                      ),
                      padding: const EdgeInsets.all(3),
                      alignment: Alignment.center,
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: <Widget>[
                        Text(
                          sc.label.toUpperCase(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 7,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF334155)),
                        ),
                        // ⭐ Badge de liaison (web l.287-291) : matière
                        //    paramétrée liée à cette colonne du modèle.
                        ...(_maternelleBinding[sc.label] ?? const <String>[])
                            .map((String subj) => Text(
                                  '↳ $subj${(_maternelleBinding[sc.label]!.length > 1 ? ' (+${_maternelleBinding[sc.label]!.length - 1})' : '')}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 5.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF059669)),
                                )),
                      ]),
                    ),
                ])),
                for (int d = 0; d < 5; d++) ...<Widget>[
                  IntrinsicHeight(
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                    Container(
                      width: _kDayColW,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        border: Border.all(
                            color: const Color(0xFFCBD5E1), width: 0.6),
                      ),
                      // ⭐ 2026-12-18 — JOUR puis date (rendu web), centré.
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: <Widget>[
                          Text(_dayLabels[d],
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 8,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF334155))),
                          Text(pedaDate(_weekStart
                                  .add(Duration(days: d))
                                  .toIso8601String()
                                  .substring(0, 10)),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 6.5, color: Color(0xFF94A3B8))),
                        ],
                      ),
                    ),
                    for (final _MatSubCol sc in cols)
                      _maternelleCell(sc, d, locked),
                  ])),
                  // ⭐ Observation du DIRECTEUR par jour (web l.297-306) :
                  //    ligne rouge « Dir. » colSpan sous chaque jour.
                  if (pedaHtmlToPlain(_entriesRaw[_days[d]] is Map<String, dynamic>
                              ? (((_entriesRaw[_days[d]]
                                      as Map<String, dynamic>)['directorObservation'] ??
                                      '')
                                      .toString())
                              : '')
                          .trim()
                          .isNotEmpty)
                    Container(
                      width: _kDayColW + cols.length * _kSubjectColW,
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        border: Border.all(color: const Color(0xFFFECACA)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text('Dir. — Observation du Directeur',
                              style: TextStyle(
                                  fontSize: 7,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFFDC2626))),
                          Text(
                            pedaHtmlToPlain(((_entriesRaw[_days[d]]
                                        as Map<String, dynamic>)['directorObservation'] ??
                                    '')
                                .toString()),
                            style: const TextStyle(
                                fontSize: 7.5,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF7F1D1D)),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        page(pages[0].$1, pages[0].$2),
        const SizedBox(height: 14),
        page(pages[1].$1, pages[1].$2),
        // ⭐ Pieds de page (web l.356-415) : zone « Observations » gauche
        //    (champ observations) + zone droite (entries.__footerRight__).
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('Observations',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite700)),
                  const SizedBox(height: 5),
                  TextFormField(
                    controller: _obsCtrl,
                    maxLines: 3,
                    enabled: !locked,
                    style: const TextStyle(fontSize: 11.5),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Observations de la semaine…',
                      fillColor: const Color(0xFFF8FAFC),
                      filled: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('Observations (droite)',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite700)),
                  const SizedBox(height: 5),
                  TextFormField(
                    controller: _footerRightCtrl,
                    maxLines: 3,
                    enabled: !locked,
                    style: const TextStyle(fontSize: 11.5),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Observations…',
                      fillColor: const Color(0xFFF8FAFC),
                      filled: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Cellule maternelle : zone riche + toggle « Fiche à préparer »/« Fiche »
  /// (marquage MANUEL par activité — primaire seul a l'auto-marquage).
  Widget _maternelleCell(_MatSubCol sc, int dayIdx, bool locked) {
    final String key =
        '${_days[dayIdx]}|${_maternelleWriteKey(sc.label)}';
    final String text = _maternelleRead(sc.label, dayIdx);
    final bool htmlEmpty =
        (_cellHtml[key] ?? '').trim().isEmpty;
    final Map<String, dynamic> dayMap =
        (_fichesAPreparer[_days[dayIdx]] as Map<String, dynamic>?) ??
            const <String, dynamic>{};
    final bool ficheMarquee =
        pedaNormaliserFichesAPreparer(dayMap[sc.label]).isNotEmpty;
    return Container(
      width: _kSubjectColW,
      height: 96,
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
      ),
      child: Column(
        children: <Widget>[
          Expanded(
            child: InkWell(
              onTap: locked
                  ? null
                  : () => _editCell(context, key, sc.label, dayIdx),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: PedaHtmlText(
                    html: !htmlEmpty
                        ? _cellHtml[key]!
                        : pedaPlainToHtmlRich(text),
                    fontSize: 7.5,
                    weight: FontWeight.w600,
                    maxLines: 5,
                    color: text.isEmpty
                        ? const Color(0xFFCBD5E1)
                        : HelmPalette.graphite700,
                  ),
                ),
              ),
            ),
          ),
          // ⭐ Toggle « Fiche à préparer »/« Fiche » ambre/vert (web l.106-140).
          InkWell(
            onTap: locked
                ? null
                : () => setState(() {
                      final Map<String, dynamic> dm =
                          (_fichesAPreparer[_days[dayIdx]] ??=
                              <String, dynamic>{}) as Map<String, dynamic>;
                      if (ficheMarquee) {
                        dm.remove(sc.label);
                      } else {
                        dm[sc.label] = <Map<String, String>>[
                          <String, String>{'nom': ''}
                        ];
                      }
                    }),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1.5),
              color: ficheMarquee
                  ? const Color(0xFFDCFCE7)
                  : const Color(0xFFFEF3C7),
              child: Text(
                ficheMarquee ? 'Fiche ✓' : 'Fiche à préparer',
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 6.5,
                    fontWeight: FontWeight.w900,
                    color: ficheMarquee
                        ? const Color(0xFF166534)
                        : const Color(0xFFB45309)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _signatureRow(String status) {
    final String directorName =
        _journal?['directorName']?.toString() ?? 'Le Directeur / La Directrice';
    final String? directorSig =
        status == 'VALIDATED'
            ? (_journal?['directorSignature']?.toString() ??
                _journal?['directorSig']?.toString() ?? '')
            : '';
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Visa du $directorName',
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite700),
              ),
              const SizedBox(height: 4),
              // ⭐ Parité web (CahierJournalTab l.1947-1966) : la signature du
              //    directeur n'est visible QUE si VALIDATED ; badge Signé/En
              //    attente sinon.
              if (directorSig != null && directorSig.isNotEmpty)
                PedaSignatureImage(dataUrl: directorSig, height: 40)
              else
                Text(
                  status == 'VALIDATED'
                      ? 'Cahier journal validé — signature apposée'
                      : status == 'SUBMITTED'
                          ? 'Cahier journal soumis — en attente…'
                          : status == 'REJECTED'
                              ? 'Rejeté — à corriger'
                              : 'La signature du directeur apparaîtra après validation',
                  style: const TextStyle(
                      fontSize: 9,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500),
                ),
            ],
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Visa du Titulaire',
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite700),
              ),
              const SizedBox(height: 4),
              if (_signature != null)
                PedaSignatureImage(dataUrl: _signature!, height: 40)
              else
                Text(
                  'Aucune signature — créez-la côté web (Paramètres) ou via '
                  'l\u2019onglet Matériel (Signer la réception).',
                  style: const TextStyle(
                      fontSize: 9,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500),
                ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Bloc « Fiches à préparer » ──
  Widget _fichesToPrepareBlock() {
    if (_journalId == null) return const SizedBox.shrink();
    final dynamic stats = _fichesInfo?['stats'];
    if (stats is! Map<String, dynamic>) return const SizedBox.shrink();
    final int planifiees = (stats['totalFichesManquantes'] as num?)?.toInt() ?? 0;
    final int preparees = (stats['totalFichesPreparees'] as num?)?.toInt() ?? 0;
    final int total = (stats['totalFiches'] as num?)?.toInt() ?? 0;
    final bool allReady = stats['toutesFichesPreparees'] == true;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: allReady ? const Color(0xFFF0FDF4) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: allReady ? const Color(0xFF86EFAC) : const Color(0xFFFCD34D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            allReady
                ? 'Toutes les fiches pédagogiques sont préparées ✨'
                : '$planifiees fiche(s) pédagogique(s) à préparer pour cette semaine',
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w900,
                color: allReady ? const Color(0xFF166534) : const Color(0xFF92400E)),
          ),
          const SizedBox(height: 4),
          Text(
            '$preparees/$total fiches préparées',
            style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: allReady ? const Color(0xFF166534) : const Color(0xFFB45309)),
          ),
          const SizedBox(height: 6),
          PedaButton(
            label: 'Aller aux Fiches Pédagogiques',
            icon: Icons.description_outlined,
            small: true,
            onPressed: () => setState(() => _subTab = 'fiches'),
          ),
        ],
      ),
    );
  }

  // ── Travaux & Suivi de la semaine (devoirs liés) ──
  Widget _tasksBlock(BuildContext context, bool locked) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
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
              Expanded(
                child: Text(
                  'Travaux & Suivi de la semaine',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
              PedaButton(
                label: 'Créer un devoir lié',
                icon: Icons.add_rounded,
                small: true,
                onPressed: locked ? null : () => _homeworkModal(context),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_tasks.isEmpty)
            Text(
              'Aucun devoir/exercice/leçon lié à cette semaine.',
              style: const TextStyle(
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                  color: HelmPalette.graphite500),
            )
          else
            ..._tasks.map((Map<String, dynamic> t) {
              final dynamic stats = t['stats'] is Map<String, dynamic>
                  ? t['stats'] as Map<String, dynamic>
                  : const <String, dynamic>{};
              final String type = t['taskType']?.toString() ?? 'HOMEWORK';
              final String typeLabel = switch (type) {
                'LESSON' => 'Leçon à recopier',
                'RECITATION' => 'Récitation',
                'RESEARCH' => 'Recherche-Exposé',
                'PRACTICAL' => 'Activité pratique',
                'PROJECT' => 'Projet',
                _ => 'Devoir',
              };
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            t['title']?.toString() ?? t['description']?.toString() ?? 'Devoir',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite900),
                          ),
                        ),
                        PedaStatusBadge(
                          label: typeLabel,
                          bg: const Color(0xFFE0E7FF),
                          fg: const Color(0xFF3730A3),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '📅 Échéance ${pedaDate(t['dueDate']?.toString())} · '
                      '📊 Note max ${t['maxScore'] ?? 20}',
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                    if (stats.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        '✓ ${stats['done'] ?? 0} · ✗ ${stats['notDone'] ?? 0} · '
                        '⏳ ${stats['late'] ?? 0} / ${stats['totalStudents'] ?? 0} élèves',
                        style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.navy700),
                      ),
                    ],
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  /// Modal « Créer un devoir lié à la semaine » (POST /pedagogy-space/homeworks).
  Future<void> _homeworkModal(BuildContext context) async {
    final TextEditingController titleCtrl = TextEditingController();
    final TextEditingController descCtrl = TextEditingController();
    final TextEditingController maxCtrl = TextEditingController(text: '20');
    final TextEditingController dueCtrl = TextEditingController(
        text: _weekStart.add(const Duration(days: 4)).toIso8601String().substring(0, 10));
    String type = 'HOMEWORK';
    await pedaSheet<void>(
      context,
      title: 'Créer un devoir lié à la semaine',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          children: <Widget>[
            PedaField(
              label: 'Titre *',
              controller: titleCtrl,
              hint: 'Ex : Exercices sur les fractions',
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Description',
              controller: descCtrl,
              maxLines: 3,
            ),
            const SizedBox(height: 10),
            PedaDropdown(
              label: 'Type',
              value: type,
              items: const <(String, String)>[
                ('HOMEWORK', 'Devoir'),
                ('LESSON', 'Leçon à recopier'),
                ('RECITATION', 'Récitation'),
                ('RESEARCH', 'Recherche-Exposé'),
                ('PRACTICAL', 'Activité pratique'),
                ('PROJECT', 'Projet'),
              ],
              onChanged: (String? v) => setModal(() => type = v ?? 'HOMEWORK'),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: PedaField(
                    label: 'Note max',
                    controller: maxCtrl,
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PedaField(
                    label: 'Date d\u2019échéance *',
                    controller: dueCtrl,
                    hint: 'AAAA-MM-JJ',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: (ctx) => Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          PedaButton(
            label: 'Annuler',
            small: true,
            bg: const Color(0xFFF1F5F9),
            fg: HelmPalette.graphite700,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          const SizedBox(width: 8),
          PedaButton(
            label: 'Créer le devoir',
            busy: _busy,
            onPressed: () async {
              if (titleCtrl.text.trim().isEmpty || dueCtrl.text.trim().isEmpty) {
                pedaToast(ctx, 'Titre et échéance obligatoires', error: true);
                return;
              }
              setState(() => _busy = true);
              try {
                await widget.api.createHomework(<String, dynamic>{
                  'academicYearId': pedaAcademicYearId(ref),
                  'schoolLevelId': _journal?['schoolLevelId'],
                  'teacherId': widget.profile?.teacherId ?? pedaUserId(ref),
                  'classId': _classId,
                  'title': titleCtrl.text.trim(),
                  'description': descCtrl.text.trim(),
                  'dueDate': dueCtrl.text.trim(),
                  'taskType': type,
                  'maxScore': num.tryParse(maxCtrl.text) ?? 20,
                  'cahierJournalId': _journalId,
                });
                if (mounted) pedaToast(context, 'Devoir créé');
                if (ctx.mounted) Navigator.of(ctx).pop();
                await _loadJournal();
              } catch (e) {
                if (ctx.mounted) pedaToast(ctx, '$e', error: true);
              } finally {
                if (mounted) setState(() => _busy = false);
              }
            },
          ),
        ],
      ),
    );
  }

  // ── Sauvegarde / soumission ──
  /// Snapshot de l'état pour l'autosave (web useAutoSave l.468-475).
  Map<String, dynamic> _autosaveState() => <String, dynamic>{
        'entries': _buildEntriesPayload(),
        'observations': _obsCtrl.text.trim(),
        'footerRight': _footerRightCtrl.text.trim(),
      };

  /// ⭐ AUTOSAVE 10 s — PUT silencieux ?source=autosave si l'état a changé
  ///    (web useAutoSave l.477-519) ; jamais sur registre verrouillé.
  Future<void> _autosaveTick() async {
    if (!mounted || _journalId == null || _busy || _loading) return;
    final String status = _journal?['status']?.toString() ?? 'DRAFT';
    if (status == 'SUBMITTED' || status == 'VALIDATED') return;
    final String snap = jsonEncode(_autosaveState());
    if (snap == _autosaveSnapshot) return;
    _autosaveSnapshot = snap;
    try {
      await widget.api.updateCahierJournal(
        _journalId!,
        _journalSavePayload(),
        autosave: true,
      );
      if (mounted) setState(() => _lastSavedAt = DateTime.now());
    } catch (_) {
      // Silencieux — l'indicateur web est resté discret sur erreur aussi.
    }
  }

  /// ⭐ 2026-12-15 — PAYLOAD DE SAVE FORME WEB (CahierJournalTab l.1058-1069) :
  ///    {entries(+__fichesAPreparer__/__footerRight__), observations,
  ///    directorName, teacherSignature, directorSignature} — la signature du
  ///    titulaire part avec le cahier (le directeur la voit + PDF), et le
  ///    directorSignature renvoyé intact évite tout écrasement.
  Map<String, dynamic> _journalSavePayload() => <String, dynamic>{
        'entries': _buildEntriesPayload(),
        'observations': _obsCtrl.text.trim(),
        'directorName': _journal?['directorName']?.toString() ?? '',
        'teacherSignature': _signature ?? '',
        'directorSignature':
            _journal?['directorSignature']?.toString() ?? '',
      };

  /// Anti-vide web (l.1026-1042) : « aucun contenu » = aucune cellule ET
  /// aucune observation ET aucune signature ET aucune fiche marquée.
  bool get _journalVide {
    final bool cellules =
        _cellContent.values.any((String v) => v.trim().isNotEmpty);
    final bool obs = _obsCtrl.text.trim().isNotEmpty ||
        _footerRightCtrl.text.trim().isNotEmpty;
    final bool sig = (_signature ?? '').trim().isNotEmpty;
    final bool fiches = _fichesAPreparer.isNotEmpty;
    return !cellules && !obs && !sig && !fiches;
  }

  Future<void> _saveJournal(BuildContext context) async {
    if (_journalId == null) return;
    if (_journalVide) {
      pedaToast(context,
          'Aucun contenu à enregistrer… Remplissez au moins une cellule',
          error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.updateCahierJournal(_journalId!, _journalSavePayload());
      if (!mounted) return;
      setState(() {
        _lastSavedAt = DateTime.now();
        _autosaveSnapshot = jsonEncode(_autosaveState());
      });
      pedaToast(context, 'Cahier journal enregistré');
      await _loadJournal();
      // ⭐ Parité web (handleJournalSaved l.134-152) : après Enregistrer,
      //    bascule automatique vers l'onglet Fiches Pédagogiques.
      if (mounted) setState(() => _subTab = 'fiches');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// ⭐ 2026-12-15 — payload entries FORME WEB (l.477-492) : {jour: {colonne:
  ///    html}} avec les clés réservées conservées telles quelles. Le texte
  ///    saisi sur mobile est converti en HTML sûr (\n → <br>) pour rester
  ///    lisible par l'éditeur riche du web — et réciproquement au chargement.
  ///    Inclut __fichesAPreparer__ (sous-matières par cellule) et
  ///    __footerRight__ (zone droite maternelle) — miroir web l.477-492.
  Map<String, dynamic> _buildEntriesPayload() {
    final Map<String, dynamic> out = <String, dynamic>{
      for (final MapEntry<String, dynamic> e in _entriesRaw.entries)
        if (e.key.startsWith('__')) e.key: e.value,
    };
    // Jours de la semaine : fusion raw + cellules éditées.
    for (int i = 0; i < _days.length; i++) {
      final String day = _days[i];
      final Map<String, dynamic> dayMap = <String, dynamic>{};
      final dynamic rawDay = _entriesRaw[day];
      if (rawDay is Map<String, dynamic>) {
        dayMap.addAll(rawDay);
      }
      for (final MapEntry<String, String> e in _cellContent.entries) {
        final int sep = e.key.indexOf('|');
        if (sep <= 0) continue;
        final String cellDay = e.key.substring(0, sep);
        final String cellCol = e.key.substring(sep + 1);
        if (cellDay != day) continue;
        if (e.value.trim().isEmpty) {
          dayMap.remove(cellCol);
        } else if (cellCol == 'directorObservation') {
          dayMap[cellCol] = e.value.trim(); // texte brut du directeur
        } else {
          dayMap[cellCol] = pedaPlainToHtmlRich(e.value.trim());
        }
      }
      out[day] = dayMap;
    }
    // Clés réservées pilotées par l'état mobile :
    final Map<String, dynamic> fap = <String, dynamic>{};
    _fichesAPreparer.forEach((String day, dynamic cols) {
      if (cols is Map<String, dynamic> && cols.isNotEmpty) {
        fap[day] = Map<String, dynamic>.from(cols);
      }
    });
    if (fap.isNotEmpty) out['__fichesAPreparer__'] = fap;
    if (_footerRightCtrl.text.trim().isNotEmpty) {
      out['__footerRight__'] = pedaPlainToHtmlRich(_footerRightCtrl.text.trim());
    }
    return out;
  }

  /// Modal « Soumettre au directeur » — cases Lun/Ven + avertissement.
  Future<void> _submitModal(BuildContext context) async {
    final Set<String> days = _dayLabels.toSet();
    await pedaSheet<void>(
      context,
      title: 'Soumettre au directeur',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          shrinkWrap: true,
          children: <Widget>[
            PedaInfoRow(label: 'Classe', value: _currentClass?.className ?? '—'),
            PedaInfoRow(label: 'Semaine', value: 'du ${pedaDate(_weekIso)}'),
            const SizedBox(height: 10),
            Text(
              'Jours à soumettre (fiches pédagogiques liées)',
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
            const SizedBox(height: 6),
            PedaChipMulti(
              options: <(String, String)>[
                for (int i = 0; i < 5; i++) (_dayLabels[i], _dayLabels[i]),
              ],
              selected: days,
              onToggle: (String id) => setModal(() {
                days.contains(id) ? days.remove(id) : days.add(id);
              }),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                InkWell(
                  onTap: () => setModal(() {
                    days
                      ..clear()
                      ..addAll(_dayLabels);
                  }),
                  child: const Text('Tout sélectionner',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy700)),
                ),
                const SizedBox(width: 10),
                InkWell(
                  onTap: () => setModal(() => days.clear()),
                  child: const Text('Tout désélectionner',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite500)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            PedaBanner(
              text: '⚠️ La soumission est irréversible : le directeur sera '
                  'notifié par email, WhatsApp et SMS.',
              bg: const Color(0xFFFFF1F2),
              fg: const Color(0xFF9F1239),
              icon: Icons.warning_amber_outlined,
            ),
          ],
        ),
      ),
      actions: (ctx) => Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          PedaButton(
            label: 'Annuler',
            small: true,
            bg: const Color(0xFFF1F5F9),
            fg: HelmPalette.graphite700,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          const SizedBox(width: 8),
          PedaButton(
            label: 'Soumettre',
            busy: _busy,
            bg: const Color(0xFF0E9F6E),
            onPressed: () async {
              if (_journalId == null) return;
              setState(() => _busy = true);
              try {
                await _saveJournalInternal();
                final Map<String, dynamic>? resp = await widget.api
                    .submitCahierJournalWithFiches(
                        _journalId!, days.toList());
                if (mounted) {
                  // ⭐ Toasts web (l.1141-1143) : soumission + fiches
                  //    comptées côté backend.
                  final int totalFiches =
                      (resp?['totalFiches'] as num?)?.toInt() ?? 0;
                  pedaToast(
                      context, 'Cahier journal soumis au directeur');
                  if (totalFiches > 0) {
                    pedaToast(context,
                        '$totalFiches fiche(s) pédagogique(s) soumise(s) — le directeur a été notifié');
                  }
                }
                if (ctx.mounted) Navigator.of(ctx).pop();
                await _loadJournal();
                // ⭐ Parité web (handleJournalSubmitted) : bascule vers
                //    l'onglet Fiches après soumission.
                if (mounted) setState(() => _subTab = 'fiches');
              } catch (e) {
                if (ctx.mounted) pedaToast(ctx, '$e', error: true);
              } finally {
                if (mounted) setState(() => _busy = false);
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _saveJournalInternal() async {
    if (_journalId == null) return;
    await widget.api.updateCahierJournal(_journalId!, _journalSavePayload());
  }

  Future<void> _pdf(BuildContext context) async {
    if (_journalId == null) return;
    // ⭐ 2026-12-11 — PDF via l'API directe (découplage Vercel).
    pedaPdfShare(
      context,
      'Cahier Journal — ${_currentClass?.className ?? ''}',
      '/pedagogy-space/cahier-journal/$_journalId/export?format=pdf',
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SOUS-ONGLET FICHES PÉDAGOGIQUES (PedagogicalSheetsTab.tsx)
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyFichesTab extends ConsumerStatefulWidget {
  const PedagogyFichesTab({
    super.key,
    required this.api,
    required this.profile,
    this.journalId,
    this.fichesInfo,
    this.weekStart,
    this.initialClassId,
    this.classes,
    this.subjectsAvail,
    this.onSaved,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final String? journalId;
  // ⭐ 2026-12-15 — contexte du cahier journal : stats « fiches à préparer »
  //    (matieresPlanifiees), semaine, classe courante → bloc FichesAPreparer
  //    (miroir CJFC l.546-852) + pré-remplissage des fiches (jour/matière).
  final Map<String, dynamic>? fichesInfo;
  final String? weekStart;
  final String? initialClassId;
  final List<PedaMyClass>? classes;
  // ⭐ Matières disponibles (sélecteur « Matière / Domaine d'activité » des
  //    fiches maternelle + auto-remplissage du n° de domaine — web l.588-605).
  final List<Map<String, dynamic>>? subjectsAvail;
  final VoidCallback? onSaved;

  @override
  ConsumerState<PedagogyFichesTab> createState() => _PedagogyFichesTabState();
}

class _PedagogyFichesTabState extends ConsumerState<PedagogyFichesTab> {
  bool _loading = true;
  bool _busy = false;
  List<Map<String, dynamic>> _fiches = const <Map<String, dynamic>>[];
  List<PedaMyClass> _classes = const <PedaMyClass>[];
  String? _classId;
  String _typeFilter = '';

  static const Map<String, String> _sheetTypeLabels = <String, String>{
    'MATH': 'Mathématiques',
    'FRANCAIS': 'Français',
    'EST': 'EST',
    'ES': 'Éducation Sociale',
    'EA': 'Éducation Artistique',
    'EPS': 'EPS',
    'STANDARD': 'Anglais / Informatique (fiche standard)',
    'DOMAINE': 'Domaine (n° à renseigner)',
    'DOMAINE_1': 'Domaine 1',
    'DOMAINE_2': 'Domaine 2',
    'DOMAINE_3': 'Domaine 3',
    'DOMAINE_4': 'Domaine 4',
    'DOMAINE_5': 'Domaine 5',
  };

  @override
  void initState() {
    super.initState();
    // ⭐ Classe courante du cahier journal transmise par le conteneur (web
    //    initialClassId — CJFC l.366-380).
    _classId = widget.initialClassId;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final List<PedaMyClass> classes = widget.classes ?? await widget.api
          .getRaw('/pedagogy-space/my-classes',
              <String, dynamic>{'teacherId': widget.profile?.teacherId ?? pedaUserId(ref), 'academicYearId': yearId})
          .then((dynamic d) => (d is List
              ? d.whereType<Map<String, dynamic>>().map(PedaMyClass.fromJson).toList()
              : const <PedaMyClass>[]));
      final List<Map<String, dynamic>> fiches = await widget.api.fiches(
        yearId,
        _classId,
        _typeFilter.isEmpty ? null : _typeFilter,
        teacherId: widget.profile?.teacherId ?? pedaUserId(ref),
      );
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _classId ??= classes.isNotEmpty ? classes.first.classId : null;
        _fiches = fiches;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  PedaMyClass? get _currentClass => _classes
      .where((PedaMyClass c) => (c.classId ?? c.id) == _classId)
      .firstOrNull;

  /// Classe maternelle ? (détection web PedagogicalSheetsTab l.579-583 +
  /// CahierJournalTab l.680-691 : niveau de la classe).
  bool get _isMaternelleClass {
    final PedaMyClass? c = _currentClass;
    final String level =
        '${c?.schoolLevelName ?? ''} ${c?.className ?? ''}'.toUpperCase();
    return level.contains('MATERN') || level.contains('MAT '); 
  }

  // ═════════════════════════════════════════════════════════════════════════
  // ⭐ BLOC « FICHES À PRÉPARER » — miroir FichesAPreparer web (CJFC
  //    l.546-852) : récap + liste jour → matière → sous-matière avec boutons
  //    « Préparer » / « Voir » + « Créer une fiche libre ».
  // ═════════════════════════════════════════════════════════════════════════

  static const List<String> _dayKeysLower =
      <String>['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi'];

  /// Date ISO du jour de la semaine courante du cahier journal.
  String? _dateForDay(String jour) {
    final String? ws = widget.weekStart;
    if (ws == null || ws.length < 10) return null;
    final int idx = _dayKeysLower.indexOf(jour.toLowerCase());
    if (idx < 0) return null;
    final DateTime d = DateTime.parse(ws).add(Duration(days: idx));
    return d.toIso8601String().substring(0, 10);
  }

  /// Type de fiche déduit d'une matière (mapping conteneur web l.510-515 +
  /// groupes du cahier journal ; maternelle → DOMAINE_n automatique).
  String _sheetTypeForMatiere(String matiere) {
    if (_isMaternelleClass) {
      return pedaMaternelleSheetTypeFor(matiere) ?? 'DOMAINE';
    }
    final String n = pedaNormFr(matiere);
    if (n.contains('francais')) return 'FRANCAIS';
    if (RegExp(r'\bmath').hasMatch(n)) return 'MATH';
    if (n.contains('education sociale') || n.contains('morale') ||
        n.contains('civisme') || n.contains('histoire') ||
        n.contains('geographie')) {
      return 'ES';
    }
    if (n.contains('education artistique') || n.contains('chant') ||
        n.contains('poesie') || n.contains('dessin') || n.contains('couture')) {
      return 'EA';
    }
    if (n == 'eps' || n.contains('education physique')) return 'EPS';
    if (n == 'est' || n.contains('scientifique') || n.contains('technologi')) {
      return 'EST';
    }
    return 'STANDARD';
  }

  /// Ouvre l'éditeur pré-rempli pour une (jour × matière × sous-matière).
  Future<void> _prepareFiche({
    required String jour,
    required String matiere,
    String sousMatiere = '',
    Map<String, dynamic>? existing,
  }) async {
    final bool saved = await _ficheEditor(context, existing,
        initialSheetType: _sheetTypeForMatiere(matiere),
        initialMatiereSpecifique: sousMatiere,
        initialLessonDate: _dateForDay(jour));
    if (saved) {
      await _load();
      widget.onSaved?.call();
    }
  }

  Widget _fichesAPreparerBlock() {
    final Map<String, dynamic>? info = widget.fichesInfo;
    if (info == null) return const SizedBox.shrink();
    final dynamic stats = info['stats'];
    if (stats is! Map<String, dynamic>) return const SizedBox.shrink();
    final int manquantes =
        (stats['totalFichesManquantes'] as num?)?.toInt() ?? 0;
    final int preparees =
        (stats['totalFichesPreparees'] as num?)?.toInt() ?? 0;
    final int total = (stats['totalFiches'] as num?)?.toInt() ?? 0;
    final bool allReady = stats['toutesFichesPreparees'] == true;
    final dynamic mp = info['matieresPlanifiees'];

    // Index fiches par id pour l'action « Voir ».
    final Map<String, Map<String, dynamic>> byId = <String, Map<String, dynamic>>{
      for (final Map<String, dynamic> f in _fiches)
        f['id']?.toString() ?? '': f,
    };

    final List<Widget> rows = <Widget>[];
    if (mp is Map<String, dynamic>) {
      for (final String jour in _dayKeysLower) {
        final dynamic dayInfo =
            mp[jour] ?? mp['${jour[0].toUpperCase()}${jour.substring(1)}'];
        if (dayInfo is! List) continue;
        for (final Map<String, dynamic> m
            in dayInfo.whereType<Map<String, dynamic>>()) {
          final String matiere = m['matiere']?.toString() ?? '';
          if (matiere.isEmpty) continue;
          final String? ficheId = m['ficheId']?.toString();
          final dynamic sous = m['sousMatieres'];
          final List<Map<String, String>> sousList =
              pedaNormaliserFichesAPreparer(sous);
          if (sousList.isEmpty) {
            rows.add(_fapRow(jour, matiere, '', m, ficheId, byId));
          } else {
            for (final Map<String, String> sm in sousList) {
              rows.add(_fapRow(jour, matiere, sm['nom'] ?? '', m, ficheId, byId));
            }
          }
        }
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: allReady ? const Color(0xFFF0FDF4) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color:
                allReady ? const Color(0xFF86EFAC) : const Color(0xFFFCD34D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            allReady
                ? 'Toutes les fiches pédagogiques sont préparées ✨'
                : '$manquantes fiche(s) pédagogique(s) à préparer pour cette semaine',
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w900,
                color:
                    allReady ? const Color(0xFF166534) : const Color(0xFF92400E)),
          ),
          const SizedBox(height: 4),
          Text('$preparees/$total fiches préparées',
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: allReady
                      ? const Color(0xFF166534)
                      : const Color(0xFFB45309))),
          if (rows.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            ...rows,
          ],
          const SizedBox(height: 8),
          PedaButton(
            label: 'Créer une fiche libre',
            icon: Icons.add_rounded,
            small: true,
            onPressed: () => _prepareFiche(
                jour: _dayKeysLower.first, matiere: ''),
          ),
        ],
      ),
    );
  }

  Widget _fapRow(String jour, String matiere, String sous,
      Map<String, dynamic> m, String? ficheId,
      Map<String, Map<String, dynamic>> byId) {
    final String label = sous.isEmpty
        ? '${pedaAffichageMatiere(matiere)} — '
            '${jour[0].toUpperCase()}${jour.substring(1)}'
        : '${pedaAffichageMatiere(matiere)} · $sous — '
            '${jour[0].toUpperCase()}${jour.substring(1)}';
    String? st;
    if (sous.isEmpty) {
      st = (m['fichePreparede'] == true || m['ficheId'] != null) ? 'DRAFT' : null;
    } else {
      final dynamic sList = m['sousMatieres'];
      if (sList is List) {
        for (final Map<String, dynamic> sm
            in sList.whereType<Map<String, dynamic>>()) {
          if ((sm['nom']?.toString() ?? '') == sous && sm['ficheId'] != null) {
            st = sm['ficheStatut']?.toString() ?? 'DRAFT';
          }
        }
      }
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: st == 'VALIDATED'
            ? const Color(0xFFECFDF5)
            : st != null
                ? const Color(0xFFF0FDF4)
                : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: st == 'VALIDATED'
                ? const Color(0xFF6EE7B7)
                : st != null
                    ? const Color(0xFFA7F3D0)
                    : const Color(0xFFFCD34D)),
      ),
      child: Row(children: <Widget>[
        Expanded(
          child: Text(label,
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite900)),
        ),
        if (st == null)
          PedaButton(
            label: 'Préparer',
            small: true,
            busy: _busy,
            onPressed: () => _prepareFiche(
                jour: jour, matiere: matiere, sousMatiere: sous),
          )
        else ...<Widget>[
          PedaStatusBadge(
            label: st == 'VALIDATED' ? 'Validée' : 'Préparée',
            bg: st == 'VALIDATED'
                ? const Color(0xFFDCFCE7)
                : const Color(0xFFD1FAE5),
            fg: st == 'VALIDATED'
                ? const Color(0xFF166534)
                : const Color(0xFF065F46),
          ),
          const SizedBox(width: 6),
          PedaButton(
            label: 'Voir',
            small: true,
            bg: const Color(0xFFF1F5F9),
            fg: HelmPalette.graphite700,
            onPressed: () {
              final Map<String, dynamic>? f =
                  ficheId != null ? byId[ficheId] : null;
              if (f != null) _prepareFiche(jour: jour, matiere: matiere, existing: f);
            },
          ),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement des fiches…');
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ⭐ Bloc « Fiches à préparer » (miroir web CJFC FichesAPreparer).
          _fichesAPreparerBlock(),
          if (_classId == null)
            const PedaEmptyState(
              message: 'Sélectionnez une classe pour afficher les fiches.',
              icon: Icons.description_outlined,
            )
          else
            // ⭐ 2026-12-14 — PANNEAU UNIQUE (sélecteurs + boutons + fiches
            //    dans une seule carte, parité web).
            PedaPanel(
              title: 'Fiches pédagogiques',
              controls: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  PedaDropdown(
                    label: 'Classe (obligatoire)',
                    value: _classId,
                    items: _classes
                        .map((PedaMyClass c) =>
                            ((c.classId ?? c.id), c.className ?? 'Classe') as (String, String))
                        .toList(),
                    onChanged: (String? v) async {
                      setState(() => _classId = v);
                      await _load();
                    },
                  ),
                  const SizedBox(height: 8),
                  PedaFilterRow(
                    label: 'TYPE DE FICHE',
                    options: <(String, String)>[
                      const ('', 'Tous les types'),
                      ..._sheetTypeLabels.entries
                          .map((MapEntry<String, String> e) => (e.key, e.value) as (String, String)),
                    ],
                    selectedId: _typeFilter,
                    onSelect: (String id) {
                      setState(() => _typeFilter = id);
                      _load();
                    },
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: <Widget>[
                      PedaButton(
                        label: 'Réutiliser fiche année précédente',
                        icon: Icons.history_rounded,
                        small: true,
                        bg: const Color(0xFF0E9F6E),
                        onPressed: () => _previousYearsModal(context),
                      ),
                      PedaButton(
                        label: 'Nouvelle fiche',
                        icon: Icons.add_rounded,
                        small: true,
                        onPressed: () => _ficheEditor(context, null),
                      ),
                    ],
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const SizedBox(height: 2),
                  if (_fiches.isEmpty)
                    const PedaEmptyState(
                      message: 'Aucune fiche pédagogique — Créez votre première fiche '
                          'en cliquant sur "Nouvelle fiche".',
                      icon: Icons.description_outlined,
                    )
                  else
                    ..._fiches.map((Map<String, dynamic> f) => _ficheCard(context, f)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _ficheCard(BuildContext context, Map<String, dynamic> f) {
    final String type = f['sheetType']?.toString() ?? 'STANDARD';
    final String status = f['status']?.toString() ?? 'DRAFT';
    final String title = f['titre']?.toString() ?? f['title']?.toString() ?? 'Fiche';
    final bool maternelle =
        type == 'DOMAINE' || RegExp(r'^DOMAINE_[1-5]$').hasMatch(type);
    // ⭐ Ligne méta web (PedagogicalSheetsTab l.2877-2892) : date leçon +
    //    variante selon le type de fiche.
    final String metaDate = pedaDate(
        f['lessonDate']?.toString() ?? f['adminDate']?.toString() ?? f['createdAt']?.toString());
    String metaType;
    if (maternelle) {
      final dynamic mc = f['maternelleContent'];
      final String num =
          mc is Map ? (mc['domainNumber']?.toString() ?? '') : '';
      metaType = num.isEmpty ? 'Domaine' : 'Domaine $num';
    } else if (type == 'FRANCAIS') {
      final String ms = f['matiereSpecifique']?.toString() ?? '';
      final String u = f['unite']?.toString() ?? '';
      final String e = f['etape']?.toString() ?? '';
      metaType = <String>[
        if (ms.isNotEmpty) ms,
        if (u.isNotEmpty) 'Unité $u',
        if (e.isNotEmpty) 'Étape $e',
      ].join(' · ');
    } else if ((f['matiereSpecifique']?.toString() ?? '').isNotEmpty) {
      metaType = f['matiereSpecifique']!.toString();
    } else {
      final String fn = f['fn']?.toString() ?? '';
      final String san = f['san']?.toString() ?? '';
      final String seance = f['seance']?.toString() ?? '';
      metaType = <String>[
        if (fn.isNotEmpty) 'Fn°$fn',
        if (san.isNotEmpty) 'SA N°$san',
        if (seance.isNotEmpty) 'Séance $seance',
      ].join(' · ');
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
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
              PedaStatusBadge(
                label: _sheetTypeLabels[type] ?? type,
                bg: const Color(0xFFEFF6FF),
                fg: HelmPalette.navy700,
              ),
              const SizedBox(width: 6),
              _statusBadge(status),
              const Spacer(),
              Text(metaDate,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500)),
            ],
          ),
          if (metaType.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(metaType,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.navy700)),
          ],
          if ((f['theme'] ?? f['THEME'])?.toString().isNotEmpty == true)
            Text(
              'Thème : ${pedaHtmlToPlain(f['theme']?.toString() ?? f['THEME']!.toString())}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          const SizedBox(height: 4),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite900),
          ),
          const SizedBox(height: 3),
          // ⭐ Ligne web l.2899 : {classe} • {effectif} élèves.
          Text(
            '${f['className']?.toString() ?? _currentClass?.className ?? '—'} • '
            '${(f['totalStudents'] as num?)?.toInt() ?? _currentClass?.studentsCount ?? 0} élèves',
            style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              PedaIconBtn(
                icon: Icons.edit_outlined,
                tooltip: 'Modifier',
                onPressed: () => _prepareFiche(
                    jour: _dayKeysLower.first,
                    matiere: f['sheetType']?.toString() ?? '',
                    existing: f),
              ),
              const SizedBox(width: 6),
              // ⭐ Verrou web (l.2902) : Soumettre UNIQUEMENT en DRAFT.
              if (status == 'DRAFT')
                PedaButton(
                  label: 'Soumettre',
                  small: true,
                  bg: const Color(0xFF0E9F6E),
                  busy: _busy,
                  onPressed: () => _submitFiche(context, f),
                ),
              const SizedBox(width: 6),
              PedaIconBtn(
                icon: Icons.picture_as_pdf_outlined,
                tooltip: 'PDF',
                color: const Color(0xFFDC2626),
                bg: const Color(0xFFFFF1F2),
                onPressed: () => pedaPdfShare(context, 'Fiche pédagogique', '/pedagogy-space/fiches/${f['id']}/export-pdf'),
              ),
              const SizedBox(width: 6),
              PedaIconBtn(
                icon: Icons.delete_outline_rounded,
                tooltip: 'Supprimer',
                color: const Color(0xFFE11D48),
                bg: const Color(0xFFFFF1F2),
                onPressed: () => _deleteFiche(context, f),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusBadge(String status) {
    const Map<String, (String, Color, Color)> m = <String, (String, Color, Color)>{
      'DRAFT': ('Brouillon', Color(0xFFF1F5F9), Color(0xFF64748B)),
      'SUBMITTED': ('Soumis', Color(0xFFDBEAFE), HelmPalette.navy800),
      'VALIDATED': ('Validé', Color(0xFFDCFCE7), Color(0xFF166534)),
      'REJECTED': ('Rejeté', Color(0xFFFFF1F2), Color(0xFF9F1239)),
    };
    final (String label, Color bg, Color fg) =
        m[status] ?? (status, const Color(0xFFF1F5F9), const Color(0xFF64748B));
    return PedaStatusBadge(label: label, bg: bg, fg: fg);
  }

  /// Modal « Fiches des années précédentes » — duplication vers l'année.
  Future<void> _previousYearsModal(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (_classId == null || yearId == null) return;
    setState(() => _busy = true);
    List<Map<String, dynamic>> prev = const <Map<String, dynamic>>[];
    try {
      prev = await widget.api.fichesPreviousYears(yearId, _classId!);
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
    await pedaSheet<void>(
      context,
      title: 'Fiches des années précédentes',
      builder: (BuildContext ctx) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        children: <Widget>[
          if (prev.isEmpty)
            const PedaEmptyState(
              message: 'Aucune fiche des années précédentes pour cette classe.',
              icon: Icons.history_rounded,
            )
          else
            ...prev.map((Map<String, dynamic> f) => Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              f['titre']?.toString() ?? f['title']?.toString() ?? 'Fiche',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900),
                            ),
                            Text(
                              'Créée par : ${f['teacherName'] ?? '—'} · '
                              '${pedaDate(f['createdAt']?.toString() ?? f['adminDate']?.toString())}',
                              style: const TextStyle(
                                  fontSize: 9.5, color: HelmPalette.graphite500),
                            ),
                          ],
                        ),
                      ),
                      PedaButton(
                        label: 'Dupliquer',
                        small: true,
                        busy: _busy,
                        onPressed: () => _duplicateFiche(context, f),
                      ),
                    ],
                  ),
                )),
        ],
      ),
    );
  }

  Future<void> _duplicateFiche(BuildContext context, Map<String, dynamic> source) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    setState(() => _busy = true);
    try {
      await widget.api.duplicateFicheToYear(
        source['id']?.toString() ?? '',
        <String, dynamic>{
          'targetAcademicYearId': yearId,
          'targetTeacherId': widget.profile?.teacherId ?? pedaUserId(ref),
          'targetClassId': _classId,
        },
      );
      if (mounted) pedaToast(context, 'Fiche dupliquée vers l\u2019année courante');
      if (context.mounted) Navigator.of(context).pop();
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Éditeur de fiche — feuille plein écran déléguée à _FicheEditorSheet
  /// (structure ministérielle web EXACTE : en-tête par type, I- 7 zones
  /// enrichies, I.bis par matière, II- Déroulement en tableau à lignes
  /// ajoutables, III- Retour et projection en tableau, IV- Retenons, fiche
  /// maternelle DOMAINE/DOMAINE_2, verrous de statut, payload web complet).
  /// Retourne true si la fiche a été enregistrée.
  Future<bool> _ficheEditor(
    BuildContext context,
    Map<String, dynamic>? existing, {
    String initialSheetType = 'MATH',
    String initialMatiereSpecifique = '',
    String? initialLessonDate,
  }) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (_classId == null || yearId == null) {
      pedaToast(context, 'Sélectionnez une classe et une année académique',
          error: true);
      return false;
    }
    final bool saved = (await pedaSheet<bool>(
      context,
      title: existing == null ? 'Nouvelle fiche pédagogique' : 'Modifier la fiche',
      full: true,
      builder: (BuildContext ctx) => _FicheEditorSheet(
        api: widget.api,
        profile: widget.profile,
        yearId: yearId,
        classes: _classes,
        initialClassId: _classId!,
        journalId: widget.journalId,
        existing: existing,
        maternelleClass: _isMaternelleClass,
        subjectsAvail: widget.subjectsAvail ?? const <Map<String, dynamic>>[],
        initialSheetType: initialSheetType,
        initialMatiereSpecifique: initialMatiereSpecifique,
        initialLessonDate: initialLessonDate,
        teacherId: widget.profile?.teacherId ?? pedaUserId(ref) ?? '',
        setBusy: (bool v) => _busy = v,
      ),
    )) == true;
    return saved == true;
  }

  Future<void> _submitFiche(BuildContext context, Map<String, dynamic> f) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Soumettre cette fiche au directeur ?',
      message: 'Le directeur sera notifié (email + WhatsApp + SMS).',
      confirmLabel: 'Soumettre',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await widget.api.submitFiche(f['id']?.toString() ?? '');
      if (mounted) pedaToast(context, 'Fiche soumise au directeur');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteFiche(BuildContext context, Map<String, dynamic> f) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer la fiche',
      message: 'Supprimer définitivement « ${f['titre'] ?? f['title'] ?? 'cette fiche'} » ?',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await widget.api.deleteFiche(f['id']?.toString() ?? '');
      if (mounted) pedaToast(context, 'Fiche supprimée');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SOUS-ONGLET CATALOGUE (CatalogueTab.tsx) — arbre classe→année→trimestre→mois
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyCatalogueTab extends ConsumerStatefulWidget {
  const PedagogyCatalogueTab({super.key, required this.api});

  final PedagogyApi2 api;

  @override
  ConsumerState<PedagogyCatalogueTab> createState() =>
      _PedagogyCatalogueTabState();
}

class _PedagogyCatalogueTabState extends ConsumerState<PedagogyCatalogueTab> {
  bool _loading = true;
  Map<String, dynamic>? _catalogue;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final String? userId = pedaUserId(ref);
    if (userId == null) {
      setState(() => _loading = false);
      return;
    }
    final Map<String, dynamic>? res =
        await widget.api.getRaw('/pedagogy-space/catalogue', <String, dynamic>{'teacherId': userId})
            .then((dynamic d) => d is Map<String, dynamic> ? d : null);
    if (!mounted) return;
    setState(() {
      _catalogue = res;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement du catalogue…');
    }
    final List<Map<String, dynamic>> classes =
        _catalogue?['classes'] is List
            ? (_catalogue!['classes'] as List).whereType<Map<String, dynamic>>().toList()
            : const <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> filtered = _search.trim().isEmpty
        ? classes
        : classes
            .where((Map<String, dynamic> c) =>
                (c['className']?.toString() ?? '')
                    .toLowerCase()
                    .contains(_search.trim().toLowerCase()))
            .toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ⭐ 2026-12-14 — PANNEAU UNIQUE (recherche + arbre dans une carte).
          PedaPanel(
            title: 'Catalogue',
            controls: TextField(
              onChanged: (String v) => setState(() => _search = v),
              decoration: InputDecoration(
                hintText: 'Rechercher une classe par nom (ex: CP1, CE2, 6ème...)',
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                filled: true,
                fillColor: Colors.white,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: HelmPalette.borderLight),
                ),
              ),
            ),
            child: filtered.isEmpty
                ? const PedaEmptyState(
                    message: 'Catalogue vide — Aucune classe ni cahier journal ou '
                        'fiche pédagogique trouvé.',
                    icon: Icons.folder_off_outlined,
                  )
                : Column(
                    children: <Widget>[
                      ...filtered.map(_classSection),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _classSection(Map<String, dynamic> c) {
    final String className = c['className']?.toString() ?? 'Classe';
    final List<Map<String, dynamic>> years = c['academicYears'] is List
        ? (c['academicYears'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    int journals = 0;
    int fiches = 0;
    for (final Map<String, dynamic> y in years) {
      final List<Map<String, dynamic>> trimesters = y['trimesters'] is List
          ? (y['trimesters'] as List).whereType<Map<String, dynamic>>().toList()
          : const <Map<String, dynamic>>[];
      for (final Map<String, dynamic> t in trimesters) {
        final List<Map<String, dynamic>> months = t['months'] is List
            ? (t['months'] as List).whereType<Map<String, dynamic>>().toList()
            : const <Map<String, dynamic>>[];
        for (final Map<String, dynamic> m in months) {
          final List<Map<String, dynamic>> weeks = m['weeks'] is List
              ? (m['weeks'] as List).whereType<Map<String, dynamic>>().toList()
              : const <Map<String, dynamic>>[];
          for (final Map<String, dynamic> w in weeks) {
            if (w['cahierJournal'] != null) journals++;
            if (w['fiches'] is List) fiches += (w['fiches'] as List).length;
          }
        }
      }
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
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
              const Icon(Icons.folder_rounded,
                  size: 17, color: Color(0xFFB45309)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  className,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
            ],
          ),
          Text(
            '${years.length} année(s) · $journals semaine(s) · $fiches fiche(s)',
            style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.navy700),
          ),
          const SizedBox(height: 8),
          ...years.map((Map<String, dynamic> y) =>
              _yearSection(className, y, isCurrentYear: '${y['academicYear']?['id'] ?? ''}' == (pedaAcademicYearId(ref) ?? ''))),
        ],
      ),
    );
  }

  Widget _yearSection(String className, Map<String, dynamic> y,
      {required bool isCurrentYear}) {
    final String yearLabel = y['academicYear']?['label']?.toString() ??
        y['academicYearLabel']?.toString() ??
        'Année';
    final List<Map<String, dynamic>> trimesters = y['trimesters'] is List
        ? (y['trimesters'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('📂 $yearLabel',
            style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w900,
                color: Color(0xFF3730A3))),
        const SizedBox(height: 4),
        ...trimesters.expand((Map<String, dynamic> t) sync* {
          final List<Map<String, dynamic>> months = t['months'] is List
              ? (t['months'] as List).whereType<Map<String, dynamic>>().toList()
              : const <Map<String, dynamic>>[];
          for (final Map<String, dynamic> m in months) {
            final List<Map<String, dynamic>> weeks = m['weeks'] is List
                ? (m['weeks'] as List).whereType<Map<String, dynamic>>().toList()
                : const <Map<String, dynamic>>[];
            for (final Map<String, dynamic> w in weeks) {
              final Map<String, dynamic>? cj =
                  w['cahierJournal'] is Map<String, dynamic>
                      ? w['cahierJournal'] as Map<String, dynamic>
                      : null;
              final List<Map<String, dynamic>> fiches = w['fiches'] is List
                  ? (w['fiches'] as List).whereType<Map<String, dynamic>>().toList()
                  : const <Map<String, dynamic>>[];
              final String weekLabel =
                  w['weekStartDate']?.toString() ?? w['weekStart']?.toString() ?? '';
              yield Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Semaine du ${pedaDate(weekLabel)}',
                        style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite700),
                      ),
                      if (cj != null) ...<Widget>[
                        const SizedBox(height: 4),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                'Cahier journal — ${cj['status'] ?? 'Brouillon'}',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.graphite700),
                              ),
                            ),
                            // ⭐ 2026-12-15 — PARITÉ WEB (CatalogueTab
                            //    l.245-268) : bouton « Réutiliser » → copie du
                            //    cahier journal en Brouillon pour l'année
                            //    courante (masqué sur l'année courante).
                            if (!isCurrentYear)
                              PedaIconBtn(
                                icon: Icons.copy_rounded,
                                size: 24,
                                iconSize: 12,
                                color: const Color(0xFF1D4ED8),
                                bg: const Color(0xFFEFF6FF),
                                tooltip: 'Réutiliser',
                                onPressed: () => _reuseJournal(cj['id'].toString()),
                              ),
                            // ⭐ 2026-12-16 — PARITÉ WEB (CatalogueTab l.796-802) :
                            //    « Voir le cahier journal (grille hebdo) ».
                            PedaIconBtn(
                              icon: Icons.visibility_outlined,
                              size: 24,
                              iconSize: 12,
                              color: const Color(0xFF1D4ED8),
                              bg: const Color(0xFFEFF6FF),
                              tooltip: 'Voir le cahier journal (grille hebdo)',
                              onPressed: () => _viewJournal(cj),
                            ),
                            PedaIconBtn(
                              icon: Icons.picture_as_pdf_outlined,
                              size: 24,
                              iconSize: 12,
                              color: const Color(0xFFDC2626),
                              bg: const Color(0xFFFFF1F2),
                              tooltip: 'PDF',
                              onPressed: () => pedaPdfShare(context, 'Cahier Journal', '/pedagogy-space/cahier-journal/'
                                      '${cj['id']}/export?format=pdf'),
                            ),
                          ],
                        ),
                      ],
                      ...fiches.map((Map<String, dynamic> f) => Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    'Fiche — ${f['titre'] ?? f['title'] ?? '—'} '
                                    '(${f['status'] ?? 'Brouillon'})',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 9.5,
                                        color: HelmPalette.graphite700),
                                  ),
                                ),
                                // ⭐ PARITÉ WEB (CatalogueTab l.282-302) :
                                //    « Réutiliser » fiche → dupliquée en
                                //    Brouillon pour l'année courante.
                                if (!isCurrentYear)
                                  PedaIconBtn(
                                    icon: Icons.copy_rounded,
                                    size: 24,
                                    iconSize: 12,
                                    color: const Color(0xFF1D4ED8),
                                    bg: const Color(0xFFEFF6FF),
                                    tooltip: 'Réutiliser',
                                    onPressed: () => _reuseFiche(f['id'].toString()),
                                  ),
                                // ⭐ 2026-12-16 — PARITÉ WEB (CatalogueTab
                                //    l.869-875) : « Voir la fiche en détail ».
                                PedaIconBtn(
                                  icon: Icons.visibility_outlined,
                                  size: 24,
                                  iconSize: 12,
                                  color: const Color(0xFF1D4ED8),
                                  bg: const Color(0xFFEFF6FF),
                                  tooltip: 'Voir la fiche en détail',
                                  onPressed: () => _viewFiche(f),
                                ),
                                PedaIconBtn(
                                  icon: Icons.picture_as_pdf_outlined,
                                  size: 24,
                                  iconSize: 12,
                                  color: const Color(0xFFDC2626),
                                  bg: const Color(0xFFFFF1F2),
                                  tooltip: 'PDF',
                                  onPressed: () => pedaPdfShare(context, 'Fiche pédagogique', '/pedagogy-space/fiches/'
                                          '${f['id']}/export-pdf'),
                                ),
                              ],
                            ),
                          )),
                    ],
                  ),
                ),
              );
            }
          }
        }),
      ],
    );
  }

  /// ⭐ 2026-12-15 — PARITÉ WEB (CatalogueTab l.245-268) : « Réutiliser ce
  ///    cahier journal pour l'année courante ? » → POST duplicate-to-year
  ///    {targetAcademicYearId, targetTeacherId} → Brouillon dans l'onglet
  ///    Cahier Journal.
  Future<void> _reuseJournal(String journalId) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Réutiliser ce cahier journal',
      message: 'Réutiliser ce cahier journal pour l\'année courante ? '
          'Une copie sera créée en Brouillon — vous pourrez la modifier '
          'puis la soumettre au directeur.',
      confirmLabel: 'Réutiliser',
    );
    if (!ok) return;
    final String? yearId = pedaAcademicYearId(ref);
    final String? teacherId = pedaUserId(ref);
    if (yearId == null || teacherId == null) return;
    try {
      await widget.api.postRaw(
          '/pedagogy-space/cahier-journal/$journalId/duplicate-to-year',
          <String, dynamic>{
            'targetAcademicYearId': yearId,
            'targetTeacherId': teacherId,
          });
      if (!mounted) return;
      pedaToast(context, '✅ Cahier journal réutilisé — Statut : Brouillon');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  /// ⭐ PARITÉ WEB (CatalogueTab l.282-302) : duplication d'une fiche vers
  ///    l'année courante (statut Brouillon).
  Future<void> _reuseFiche(String ficheId) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Réutiliser cette fiche',
      message: 'Réutiliser cette fiche pédagogique pour l\'année courante ? '
          'Une copie sera créée en Brouillon.',
      confirmLabel: 'Réutiliser',
    );
    if (!ok) return;
    final String? yearId = pedaAcademicYearId(ref);
    final String? teacherId = pedaUserId(ref);
    if (yearId == null || teacherId == null) return;
    try {
      await widget.api.postRaw('/pedagogy-space/fiches/$ficheId/duplicate-to-year',
          <String, dynamic>{
            'targetAcademicYearId': yearId,
            'targetTeacherId': teacherId,
          });
      if (!mounted) return;
      pedaToast(context, '✅ Fiche réutilisée — Statut : Brouillon');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  /// ⭐ 2026-12-16 — PARITÉ WEB (CatalogueTab l.796-802 + CahierJournalViewer) :
  ///    « Voir le cahier journal (grille hebdo) » — visionneuse lecture-seule.
  Future<void> _viewJournal(Map<String, dynamic> cj) async {
    final String id = cj['id']?.toString() ?? '';
    Map<String, dynamic> journal = cj;
    if (id.isNotEmpty) {
      try {
        final Map<String, dynamic>? detail = await widget.api
            .getRaw('/pedagogy-space/cahier-journal/$id', const <String, dynamic>{})
            .then((dynamic d) => d is Map<String, dynamic> ? d : null);
        if (detail != null) {
          journal = detail['journal'] is Map<String, dynamic>
              ? detail['journal'] as Map<String, dynamic>
              : detail;
        }
      } catch (_) {
        // Repli : données du catalogue (id/status/className).
      }
    }
    if (!mounted) return;
    await pedaSheet<void>(
      context,
      title: 'Voir le cahier journal (grille hebdo)',
      full: true,
      builder: (BuildContext ctx) => _CatalogueJournalViewer(journal: journal),
    );
  }

  /// ⭐ 2026-12-16 — PARITÉ WEB (CatalogueTab l.869-875) :
  ///    « Voir la fiche en détail » — visionneuse lecture-seule.
  Future<void> _viewFiche(Map<String, dynamic> f) async {
    final String id = f['id']?.toString() ?? '';
    Map<String, dynamic> fiche = f;
    if (id.isNotEmpty) {
      try {
        final Map<String, dynamic>? detail = await widget.api
            .getRaw('/pedagogy-space/fiches/$id', const <String, dynamic>{})
            .then((dynamic d) => d is Map<String, dynamic> ? d : null);
        if (detail != null) {
          fiche = detail['fiche'] is Map<String, dynamic>
              ? detail['fiche'] as Map<String, dynamic>
              : detail;
        }
      } catch (_) {
        // Repli : données du catalogue.
      }
    }
    if (!mounted) return;
    await pedaSheet<void>(
      context,
      title: 'Voir la fiche en détail',
      full: true,
      builder: (BuildContext ctx) => _CatalogueFicheViewer(fiche: fiche),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ÉDITEUR DE FICHE PÉDAGOGIQUE — PARITÉ WEB STRICTE (PedagogicalSheetsTab.tsx)
// ═══════════════════════════════════════════════════════════════════════════
// Structure ministérielle EXACTE :
//   • En-tête par type (FRANCAIS / MATH / ES / EST / EA / EPS / STANDARD) —
//     libellés et clés identiques au web (Fn°, SA N°, Séquence, Séance,
//     DOSSIER N°, THEME, Thème sous-thème SA, Unité, Étape, Matière
//     spécifique…).
//   • I- Éléments de planification — 7 zones riches (clé « evaluation » =
//     « Matériel » — même piège que le web).
//   • I.bis — sections spécifiques par matière (Phases préparatoires MATH,
//     Exercice structural FRANÇAIS avec 3 tableaux riches, Activités
//     préliminaires EST/ES/STANDARD, Proposition de nouvelles acquisitions
//     EA/EPS).
//   • II- Déroulement — tableau N° | Consignes | Résultats attendus, lignes
//     ajoutables/supprimables (deroulement = ARRAY JSONB {etape, consignes,
//     resultats} — le mobile écrivait une STRING : les tableaux web perdaient
//     les saisies mobiles).
//   • III- Retour et projection — 3 lignes fixes (Objectivation / Évaluation
//     / Projection) × Consignes + Résultats attendus.
//   • IV- Retenons + Observation générale du Directeur (HTML rendu).
//   • Fiche MATERNELLE (DOMAINE / DOMAINE_2) — en-tête ÉCOLE MATERNELLE,
//     matière→domaine automatique, DÉROULEMENT (3 lignes × Consignes/
//     Résultats ou tableau 5 colonnes Plan/Durée/Description/Formation
//     Evolution/Dosage), INTRODUCTION, RÉALISATION (+ Situation problème,
//     Question de compréhension, Activités 1/2/3 + NB), RETOUR ET PROJECTION,
//     RANGEMENT, Notes personnelles, Retenons — miroir maternelleContent.
//   • VERROUS web (l.1351) : fiche en lecture seule dès que statut ≠ DRAFT.
//   • Payload = contrat web exact (fieldMap backend confirmé).
// ═══════════════════════════════════════════════════════════════════════════

/// Clés RICHES (zones enrichies RichTextEditor web) — texte édité en marqueurs
/// légers, enregistré en HTML (pedaPlainToHtmlRich), chargé via
/// pedaHtmlToPlain.
const Set<String> _ficheRichKeys = <String>{
  'competence', 'habilete', 'prealable', 'contenu', 'methodes',
  'moyensDidactiques', 'evaluation',
  'ibis_1', 'ibis_2', 'ibis_3', 'ibis_4', 'ibis_5',
  'phase_intro_ens1', 'phase_intro_ens2', 'phase_syst_ens', 'phase_syst_app',
  'app_col1', 'app_col2', 'app_col3',
  'objectivation', 'objectivationResultat', 'evalRetour',
  'evalRetourResultat', 'projection', 'projectionResultat', 'retenons',
};

class _FicheEditorSheet extends StatefulWidget {
  const _FicheEditorSheet({
    required this.api,
    required this.profile,
    required this.yearId,
    required this.classes,
    required this.initialClassId,
    required this.maternelleClass,
    required this.subjectsAvail,
    required this.setBusy,
    required this.teacherId,
    this.journalId,
    this.existing,
    this.initialSheetType = 'MATH',
    this.initialMatiereSpecifique = '',
    this.initialLessonDate,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final String yearId;
  final List<PedaMyClass> classes;
  final String initialClassId;
  final bool maternelleClass;
  final List<Map<String, dynamic>> subjectsAvail;
  final ValueChanged<bool> setBusy;
  final String teacherId;
  final String? journalId;
  final Map<String, dynamic>? existing;
  final String initialSheetType;
  final String initialMatiereSpecifique;
  final String? initialLessonDate;

  @override
  State<_FicheEditorSheet> createState() => _FicheEditorSheetState();
}

class _FicheEditorSheetState extends State<_FicheEditorSheet> {
  static const List<(String, String)> _primaireTypes = <(String, String)>[
    ('MATH', 'Mathématiques'),
    ('FRANCAIS', 'Français'),
    ('EST', 'EST'),
    ('ES', 'Éducation Sociale'),
    ('EA', 'Éducation Artistique'),
    ('EPS', 'EPS'),
    ('STANDARD', 'Anglais / Informatique'),
  ];

  /// Clés texte (jamais de HTML).
  static const Set<String> _ficheTextKeys = <String>{
    'titre', 'theme', 'dossier', 'saTheme', 'matiereSpecifique', 'duree',
    'fn', 'san', 'sequence', 'seance', 'unite', 'etape', 'lessonDate',
    'cours', 'className',
  };

  late Map<String, dynamic> _form;
  Map<String, dynamic> _maternelle = <String, dynamic>{};
  List<Map<String, dynamic>> _deroulement = <Map<String, dynamic>>[];
  final Map<String, TextEditingController> _ctrl = <String, TextEditingController>{};
  final Map<String, TextEditingController> _mCtrl = <String, TextEditingController>{};
  bool _saving = false;
  String get _status => _form['status']?.toString() ?? 'DRAFT';
  bool get _readOnly => _status != 'DRAFT';

  PedaMyClass? _cls(String? id) => widget.classes
      .where((PedaMyClass c) => (c.classId ?? c.id) == id)
      .firstOrNull;

  bool get _isMaternelleFiche {
    final String t = _form['sheetType']?.toString() ?? '';
    return t == 'DOMAINE' || RegExp(r'^DOMAINE_[1-5]$').hasMatch(t);
  }

  // ═════════════════════════════════════════════════════════════════════════
  // ⭐ 2026-12-16 — PARITÉ WEB : « Extraire depuis des captures (IA) »
  //    (FicheAiExtractionModal.tsx) — v3 ASYNCHRONE : POST rend un jobId
  //    immédiat (le modèle vision peut prendre 1 à 2 min), puis polling du
  //    statut toutes les 2,5 s pendant au plus 5 min. Les champs extraits
  //    (contrat = clés du formulaire + maternelle.* + deroulement) sont
  //    prévisualisés puis appliqués au formulaire.
  // ═════════════════════════════════════════════════════════════════════════

  Future<void> _extractAi(BuildContext context) async {
    final Map<String, dynamic>? fields = await pedaSheet<Map<String, dynamic>>(
      context,
      title: 'Extraire le contenu d\'une fiche existante depuis des captures',
      full: true,
      builder: (BuildContext ctx) => _FicheAiExtractSheet(
        api: widget.api,
        sheetType: _form['sheetType']?.toString() ?? 'STANDARD',
        isMaternelle: _isMaternelleFiche,
        className: _form['className']?.toString() ?? '',
        matiereSpecifique: _form['matiereSpecifique']?.toString() ?? '',
        domainNumber: (_maternelle['domainNumber'] ?? '').toString(),
      ),
    );
    if (fields == null || !mounted) return;
    _applyAiFields(fields);
  }

  /// Applique les champs extraits (clés = contrat formulaire web).
  void _applyAiFields(Map<String, dynamic> fields) {
    // Aplatir « maternelle.* » comme la web flattenFieldsForPreview.
    final Map<String, dynamic> flat = <String, dynamic>{};
    fields.forEach((String k, dynamic v) {
      if (k == 'maternelle' && v is Map<String, dynamic>) {
        v.forEach((String mk, dynamic mv) => flat['maternelle.$mk'] = mv);
      } else {
        flat[k] = v;
      }
    });
    setState(() {
      flat.forEach((String k, dynamic v) {
        if (k == 'deroulement' && v is List) {
          _deroulement = v
              .whereType<Map<String, dynamic>>()
              .map((Map<String, dynamic> r) => <String, dynamic>{
                    'etape': (r['etape'] ?? r['n'] ?? '').toString(),
                    'consignes':
                        pedaHtmlToPlain((r['consignes'] ?? '').toString()),
                    'resultats':
                        pedaHtmlToPlain((r['resultats'] ?? '').toString()),
                  })
                  .toList();
          return;
        }
        if (k.startsWith('maternelle.')) {
          final String mk = k.substring('maternelle.'.length);
          if (mk == 'der5' || mk == 'deroulementIntro') {
            _maternelle[mk] = v;
          } else if (v is String || v is num) {
            _maternelle[mk] = pedaHtmlToPlain((v ?? '').toString());
          } else if (v is Map) {
            // 2026-12-16 — closure typée (Object, Object) refusée par
            //    Map<dynamic, dynamic>.map : paramètres dynamiques + entry
            //    explicitement typée.
            _maternelle[mk] = v.map((dynamic key, dynamic value) =>
                MapEntry<String, dynamic>(key.toString(), value));
          }
          return;
        }
        if (k == 'sheetType') return; // type choisi côté éditeur
        if (_ficheRichKeys.contains(k)) {
          _form[k] = pedaHtmlToPlain((v ?? '').toString());
        } else if (_ficheTextKeys.contains(k) || v is String || v is num) {
          _form[k] = v?.toString() ?? '';
        }
      });
    });
    // ⭐ Les controllers paresseux (_ctrl / _mCtrl) portent l'ancien texte :
    //    on les recycle pour que c(k) / m(k) relisent _form / _maternelle
    //    (sans dispose — attachés au widget courant jusqu'au rebuild).
    _ctrl.clear();
    _mCtrl.clear();
  }

  // ── Contrôleurs (créés paresseusement, pré-remplis depuis _form) ──
  TextEditingController c(String k) => _ctrl.putIfAbsent(
      k, () => TextEditingController(text: _form[k]?.toString() ?? ''));

  TextEditingController m(String k) => _mCtrl.putIfAbsent(
      k, () => TextEditingController(text: _maternelle[k]?.toString() ?? ''));

  @override
  void initState() {
    super.initState();
    _initForm();
  }

  void _initForm() {
    final PedaMyClass? cls0 = _cls(widget.initialClassId);
    // Forme web vide (emptyForm PedagogicalSheetsTab l.491-562).
    _form = <String, dynamic>{
      'classId': widget.initialClassId,
      'sheetType': widget.maternelleClass ? 'DOMAINE' : widget.initialSheetType,
      'schoolName': '',
      'className': cls0?.className ?? '',
      'academicYearLabel': '',
      'san': '', 'sequence': '', 'lessonDate': '',
      'cours': '', 'titre': '', 'duree': '', 'fn': '', 'dossier': '',
      'theme': '', 'saTheme': '', 'seance': '', 'unite': '', 'etape': '',
      'matiereSpecifique': widget.initialMatiereSpecifique,
      'competence': '', 'habilete': '', 'prealable': '', 'contenu': '',
      'methodes': '', 'moyensDidactiques': '', 'evaluation': '',
      'ibis_1': '', 'ibis_2': '', 'ibis_3': '', 'ibis_4': '', 'ibis_5': '',
      'phase_intro_ens1': '', 'phase_intro_ens2': '',
      'phase_syst_ens': '', 'phase_syst_app': '',
      'app_col1': '', 'app_col2': '', 'app_col3': '',
      'objectivation': '', 'evalRetour': '', 'projection': '',
      'objectivationResultat': '', 'evalRetourResultat': '',
      'projectionResultat': '', 'retenons': '',
      'boysCount': cls0?.boys ?? 0,
      'girlsCount': cls0?.girls ?? 0,
      'totalStudents': cls0?.studentsCount ?? 0,
      'boysPresent': cls0?.boys ?? 0,
      'girlsPresent': cls0?.girls ?? 0,
      'totalPresent': cls0?.studentsCount ?? 0,
      'boysAbsent': 0, 'girlsAbsent': 0, 'totalAbsent': 0,
      'status': 'DRAFT',
      'directorObservation': '', 'rejectionReason': '',
    };
    _deroulement = <Map<String, dynamic>>[];
    _maternelle = <String, dynamic>{};

    final Map<String, dynamic> ex = widget.existing ?? const <String, dynamic>{};
    // Fusion web (handleEdit l.1250-1309) : {...emptyForm, ...fiche}.
    ex.forEach((String k, dynamic v) {
      if (k == 'id' || k == 'maternelleContent' || k == 'deroulement') return;
      if (_ficheRichKeys.contains(k)) {
        _form[k] = pedaHtmlToPlain(v?.toString() ?? '');
      } else if (_ficheTextKeys.contains(k) || v is String || v is num) {
        _form[k] = v?.toString() ?? '';
      }
    });
    if (widget.existing == null) {
      _form['lessonDate'] = widget.initialLessonDate ??
          DateTime.now().toIso8601String().substring(0, 10);
      if (widget.maternelleClass) {
        // ⭐ Web l.2774-2791 : « FICHE DE » pré-rempli avec le nom connecté.
        final String me = widget.profile?.teacherName ?? '';
        _maternelle['ficheDe'] = me;
        _maternelle['domainNumber'] = '';
        _maternelle['domaineDu'] = '';
        _maternelle['composante'] = '';
        _maternelle['sousComposante'] = '';
        _maternelle['activiteNumero'] = '';
        _maternelle['theme'] = '';
        _maternelle['titre'] = '';
        _maternelle['section'] = '';
        _maternelle['duree'] = '';
        _maternelle['materiel'] = '';
        _maternelle['competence'] = '';
        _maternelle['capacite'] = '';
        _maternelle['habiletes'] = '';
        _maternelle['strategies'] = '';
        _maternelle['der5'] = <Map<String, String>>[];
        _maternelle['deroulementIntro'] = <String, dynamic>{
          'miseEnSituation': <String, String>{'consignes': '', 'resultats': ''},
          'acquisAnterieurs': <String, String>{'consignes': '', 'resultats': ''},
          'annonceApprentissage': <String, String>{'consignes': '', 'resultats': ''},
        };
        _maternelle['intro'] = <String, String>{
          'miseEnSituation': '', 'acquisAnterieurs': '', 'annonceApprentissage': '',
        };
        _maternelle['realisation'] = '';
        _maternelle['situationProbleme'] = '';
        _maternelle['questionComprehension'] = '';
        _maternelle['activites'] = <String, String>{
          'a1': '', 'nb2': '', 'a2': '', 'nb3': '', 'a3': '',
        };
        _maternelle['retour'] = '';
        _maternelle['evaluation'] = '';
        _maternelle['connexion'] = '';
        _maternelle['projection'] = '';
        _maternelle['rangement'] = '';
        _maternelle['notesPersonnelles'] = '';
      }
    }
    // DEROULEMENT — accepté ARRAY ou JSON string (web l.1293-1294) ;
    // legacy STRING HTML → une ligne « consignes ». Chaque ligne porte ses
    // contrôleurs (source de vérité pour le payload).
    final dynamic der = ex['deroulement'];
    List<Map<String, dynamic>> parsedRows = <Map<String, dynamic>>[];
    void rowsFrom(List<Map> src) {
      parsedRows = src
          .map((Map r) => <String, dynamic>{
                'consignes': r['consignes']?.toString() ?? '',
                'resultats': r['resultats']?.toString() ?? '',
              })
          .toList();
    }

    if (der is List) {
      rowsFrom(der.whereType<Map>().toList());
    } else if (der is String && der.trim().isNotEmpty) {
      try {
        final dynamic parsed = jsonDecode(der);
        if (parsed is List) {
          rowsFrom(parsed.whereType<Map>().toList());
        } else {
          parsedRows = <Map<String, dynamic>>[
            <String, dynamic>{'consignes': der, 'resultats': ''}
          ];
        }
      } catch (_) {
        parsedRows = <Map<String, dynamic>>[
          <String, dynamic>{'consignes': der, 'resultats': ''}
        ];
      }
    }
    _deroulement = parsedRows
        .map((Map<String, dynamic> r) => <String, dynamic>{
              'consignes': pedaHtmlToPlain(r['consignes']!.toString()),
              'resultats': pedaHtmlToPlain(r['resultats']!.toString()),
              'cCons': TextEditingController(text: r['consignes'].toString()),
              'cRes': TextEditingController(text: r['resultats'].toString()),
            })
        .toList();
    // FRANÇAIS legacy (web l.1291-1292) : phases texte → 1re colonne.
    if ((_form['sheetType'] ?? '') == 'FRANCAIS') {
      final String introLegacy = ex['phase_introductive']?.toString() ?? '';
      final String systLegacy = ex['phase_systematisation']?.toString() ?? '';
      if ((_form['phase_intro_ens1'] as String).isEmpty && introLegacy.isNotEmpty) {
        _form['phase_intro_ens1'] = pedaHtmlToPlain(introLegacy);
      }
      if ((_form['phase_syst_ens'] as String).isEmpty && systLegacy.isNotEmpty) {
        _form['phase_syst_ens'] = pedaHtmlToPlain(systLegacy);
      }
    }
    // MATERNELLE — maternelleContent JSONB ou string (web l.1274-1306).
    final dynamic mc = ex['maternelleContent'];
    if (mc != null) {
      dynamic parsed = mc;
      if (mc is String && mc.trim().isNotEmpty) {
        try {
          parsed = jsonDecode(mc);
        } catch (_) {
          parsed = null;
        }
      }
      if (parsed is Map) {
        parsed.forEach((dynamic k, dynamic v) {
          final String key = k.toString();
          final bool rich = key == 'competence' ||
              key == 'capacite' ||
              key == 'habiletes' ||
              key == 'strategies' ||
              key == 'realisation' ||
              key == 'situationProbleme' ||
              key == 'questionComprehension' ||
              key == 'retour' ||
              key == 'evaluation' ||
              key == 'connexion' ||
              key == 'projection' ||
              key == 'rangement' ||
              key.startsWith('intro.') ||
              key.startsWith('deroulementIntro.') ||
              RegExp(r'^activites\.(a1|a2|a3)$').hasMatch(key);
          if (v is Map) {
            final Map<String, dynamic> sub = <String, dynamic>{};
            v.forEach((dynamic k2, dynamic v2) {
              sub[k2.toString()] = pedaHtmlToPlain(v2?.toString() ?? '');
            });
            _maternelle[key] = sub;
          } else if (key == 'der5' && v is List) {
            _maternelle[key] = v
                .whereType<Map>()
                .map((Map r) => <String, String>{
                      for (final MapEntry<dynamic, dynamic> e in r.entries)
                        e.key.toString(): e.value?.toString() ?? '',
                    })
                .toList();
          } else {
            _maternelle[key] = rich ? pedaHtmlToPlain(v?.toString() ?? '') : (v?.toString() ?? '');
          }
        });
      }
    }
  }

  @override
  void dispose() {
    for (final TextEditingController t in _ctrl.values) {
      t.dispose();
    }
    for (final TextEditingController t in _mCtrl.values) {
      t.dispose();
    }
    for (final TextEditingController t in _d3Ctrl.values) {
      t.dispose();
    }
    for (final Map<String, dynamic> r in _deroulement) {
      (r['cCons'] as TextEditingController?)?.dispose();
      (r['cRes'] as TextEditingController?)?.dispose();
    }
    super.dispose();
  }

  // ── Observations du directeur (affichage web l.2533-2707) ──
  Map<String, dynamic> get _dirSections {
    final dynamic raw = widget.existing?['directorSectionObservations'];
    dynamic parsed = raw;
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        parsed = jsonDecode(raw);
      } catch (_) {
        parsed = null;
      }
    }
    return parsed is Map<String, dynamic> ? parsed : const <String, dynamic>{};
  }

  String _dirObs(String section) =>
      pedaHtmlToPlain(_dirSections[section]?.toString() ?? '');

  Widget _obsBox(String label, String text) {
    if (text.trim().isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('Observation du Directeur — $label',
              style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFDC2626))),
          const SizedBox(height: 3),
          Text(text,
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF7F1D1D))),
        ],
      ),
    );
  }

  Widget _sectionTitle(String t, {Color? color}) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text(t,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w900,
                color: color ?? HelmPalette.navy700)),
      );

  Widget _rich(String label, String key, {int minLines = 3, int maxLines = 8}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: PedaRichField(
          label: label,
          controller: c(key),
          minLines: minLines,
          maxLines: maxLines,
          enabled: !_readOnly,
        ),
      );

  Widget _text(String label, String key,
      {String? hint, TextInputType? keyboard}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: PedaField(
          label: label,
          controller: c(key),
          hint: hint,
          keyboardType: keyboard,
          enabled: !_readOnly,
        ),
      );

  /// Tableau 2/3 colonnes à cellules riches (tableaux FRANÇAIS I.bis).
  Widget _richTable(String title, List<String> headers, List<String> keys) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title,
                style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite700)),
            const SizedBox(height: 5),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFFCBD5E1)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      for (final String h in headers)
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            decoration: const BoxDecoration(
                              color: Color(0xFFF1F5F9),
                              border: Border(
                                  right: BorderSide(color: Color(0xFFCBD5E1))),
                            ),
                            child: Text(h,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF334155))),
                          ),
                        ),
                    ],
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      for (int i = 0; i < keys.length; i++)
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: const BoxDecoration(
                              border: Border(
                                  right: BorderSide(color: Color(0xFFCBD5E1))),
                            ),
                            child: PedaRichField(
                              label: '',
                              controller: c(keys[i]),
                              minLines: 4,
                              maxLines: 10,
                              enabled: !_readOnly,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final String sheetType = _form['sheetType']?.toString() ?? 'MATH';
    // ⭐ PEDA-B — Footer sticky : boutons toujours visibles en bas du sheet
    //    (ListView dans un Expanded, actions hors zone scrollable — miroir du
    //    footer `actions:` de pedaSheet, inapplicable ici car les boutons
    //    dépendent de l'état privé de ce widget).
    return Column(
      children: <Widget>[
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            children: <Widget>[
              // ── VERROUS / RETOURS DU DIRECTEUR ──
              if (_readOnly)
                PedaBanner(
                  text: 'Fiche en lecture seule (statut : $_status) — '
                      'seul le directeur peut la faire évoluer.',
                  bg: const Color(0xFFF1F5F9),
                  fg: const Color(0xFF64748B),
                  icon: Icons.lock_outline_rounded,
                ),
              if (_status == 'REJECTED' &&
                  (_form['rejectionReason']?.toString() ?? '').trim().isNotEmpty)
                PedaBanner(
                  text: 'Motif du rejet : ${_form['rejectionReason']}',
                  bg: const Color(0xFFFFF1F2),
                  fg: const Color(0xFF9F1239),
                  icon: Icons.warning_amber_outlined,
                ),
              if (_status != 'DRAFT' &&
                  pedaHtmlToPlain(_form['directorObservation']?.toString() ?? '')
                      .trim()
                      .isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                _obsBox('générale',
                    pedaHtmlToPlain(_form['directorObservation']!.toString())),
              ],

              // ── TYPE DE FICHE ──
              _sectionTitle('Type de fiche pédagogique',
                  color: HelmPalette.graphite700),
              if (widget.maternelleClass) ...<Widget>[
                PedaChipMulti(
                  options: const <(String, String)>[
                    ('DOMAINE', 'Fiche pédagogique domaine'),
                    ('DOMAINE_2', 'Fiche pédagogique domaine 2'),
                  ],
                  selected: <String>{sheetType},
                  onToggle: (String id) =>
                      setState(() => _form['sheetType'] = id),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Domaines 1, 3, 4 et 5 : le numéro du domaine est attribué '
                  'automatiquement selon la matière choisie.',
                  style: TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ] else
                PedaChipMulti(
                  options: _primaireTypes,
                  selected: <String>{sheetType},
                  onToggle: (String id) =>
                      setState(() => _form['sheetType'] = id),
                ),

              // ⭐ 2026-12-16 — PARITÉ WEB (FicheAiExtractionModal, l.1645-1648) :
              //    « Extraire depuis des captures (IA) » — le contexte déclaré
              //    (niveau × type × sous-matière × domaine × classe) construit le
              //    prompt d'extraction ; POST asynchrone + polling du jobId.
              if (!_readOnly) ...<Widget>[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: PedaButton(
                    label: 'Extraire depuis des captures (IA)',
                    icon: Icons.auto_awesome_outlined,
                    small: true,
                    bg: const Color(0xFF7C3AED),
                    onPressed: () => _extractAi(context),
                  ),
                ),
              ],

              // ── DOCUMENT ──
              const SizedBox(height: 10),
              if (_isMaternelleFiche)
                _maternelleDocument()
              else ...<Widget>[
                _primaireHeader(sheetType),
                _obsBox('En-tête', _dirObs('en_tete')),
                _sectionTitle('I- Éléments de planification'),
                _rich('Compétences disciplinaires', 'competence'),
                _rich('Compétences transversales', 'habilete'),
                _rich('Compétences transdisciplinaires', 'prealable'),
                _rich('Connaissances et techniques', 'contenu'),
                _rich('Stratégie objet d\u2019apprentissage', 'methodes'),
                _rich(
                    'Stratégie d\u2019enseignement/apprentissage/évaluation',
                    'moyensDidactiques'),
                // ⭐ Piège web : la clé « evaluation » stocke « Matériel ».
                _rich('Matériel', 'evaluation'),
                _primaireIbis(sheetType),
                _sectionTitle('II- Déroulement'),
                _deroulementTable(),
                _obsBox('Déroulement', _dirObs('deroulement')),
                _sectionTitle('III- Retour et projection'),
                _rich('Objectivation — Consignes', 'objectivation'),
                _rich('Objectivation — Résultats attendus', 'objectivationResultat'),
                _rich('Évaluation — Consignes', 'evalRetour'),
                _rich('Évaluation — Résultats attendus', 'evalRetourResultat'),
                _rich('Projection — Consignes', 'projection'),
                _rich('Projection — Résultats attendus', 'projectionResultat'),
                _obsBox('Retour et projection', _dirObs('retour_projection')),
                _sectionTitle('IV- Retenons', color: const Color(0xFFB45309)),
                _rich('La leçon à retenir de la séance…', 'retenons',
                    minLines: 4, maxLines: 10),
              ],

            ],
          ),
        ),
        Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(
                top: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              PedaButton(
                label: 'Annuler',
                small: true,
                bg: const Color(0xFFF1F5F9),
                fg: HelmPalette.graphite700,
                onPressed: () => Navigator.of(context).pop(),
              ),
              const SizedBox(width: 8),
              PedaButton(
                label: widget.existing == null
                    ? 'Créer la fiche'
                    : 'Mettre à jour',
                icon: Icons.save_outlined,
                busy: _saving,
                onPressed: _readOnly ? null : _save,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // EN-TÊTE PRIMAIRE PAR TYPE (web l.2215-2411)
  // ═════════════════════════════════════════════════════════════════════════

  Widget _classDropdown() => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: PedaDropdown(
          label: 'Classe',
          value: _form['classId']?.toString(),
          items: <(String, String)>[
            for (final PedaMyClass cl in widget.classes)
              ((cl.classId ?? cl.id), cl.className ?? 'Classe'),
            // Classe orpheline conservée (web l.2248-2265).
            if (widget.classes
                    .where((PedaMyClass cl) =>
                        (cl.classId ?? cl.id) ==
                        (_form['classId'] ?? '').toString())
                    .isEmpty &&
                (_form['className'] ?? '').toString().isNotEmpty)
              ((_form['classId'] ?? '').toString(), _form['className'].toString()),
          ],
          onChanged: (String? v) {
                  final PedaMyClass cls = _cls(v) ?? _cls(_form['classId'])!;
                  setState(() {
                    _form['classId'] = v;
                    _form['className'] = cls.className ?? '';
                    _form['cours'] = _form['cours'].toString().isEmpty
                        ? (cls.className ?? '')
                        : _form['cours'];
                    // Effectifs auto-remplis (web onClassChange l.1345-1348).
                    _form['boysCount'] = cls.boys;
                    _form['girlsCount'] = cls.girls;
                    _form['totalStudents'] = cls.studentsCount;
                    _form['boysPresent'] = cls.boys;
                    _form['girlsPresent'] = cls.girls;
                    _form['totalPresent'] = cls.studentsCount;
                    _form['boysAbsent'] = 0;
                    _form['girlsAbsent'] = 0;
                    _form['totalAbsent'] = 0;
                  });
                },
          enabled: !_readOnly,
        ),
      );

  Widget _primaireHeader(String sheetType) {
    final List<Widget> rows;
    final String titreLabel = sheetType == 'MATH'
        ? 'FICHE DE MATHÉMATIQUE'
        : sheetType == 'FRANCAIS'
            ? 'FICHE DE FRANÇAIS'
            : 'FICHE PÉDAGOGIQUE';
    switch (sheetType) {
      case 'FRANCAIS':
        rows = <Widget>[
          _text('Matière spécifique', 'matiereSpecifique',
              hint: 'Ex : Dictée, Grammaire, Lecture oralisée, Conjugaison…'),
          _suggestionChips(pedaSuggestionsSousMatieres('Français'),
              'matiereSpecifique'),
          _grid2(<Widget>[
            _text('Durée', 'duree'),
            _text('Unité N°', 'unite'),
          ]),
          _grid2(<Widget>[
            _text('Étape N°', 'etape'),
            _text('Date', 'lessonDate'),
          ]),
          _classDropdown(),
        ];
        break;
      case 'MATH':
        rows = <Widget>[
          _grid2(<Widget>[_text('Fn°', 'fn'), _text('SA N°', 'san')]),
          _grid2(<Widget>[
            _text('Séquence N°', 'sequence'),
            _text('Séance N°', 'seance'),
          ]),
          _grid2(<Widget>[_text('Durée', 'duree'), _text('Date', 'lessonDate')]),
          _classDropdown(),
          _text('Sous-matière', 'matiereSpecifique', hint: 'facultatif'),
          _grid2(<Widget>[
            _text('DOSSIER N°', 'dossier'),
            _text('THEME', 'theme'),
          ]),
          _text('Thème (sous-thème de la SA)', 'saTheme'),
        ];
        break;
      default:
        final String hint = switch (sheetType) {
          'ES' => 'Morale, Civisme, Histoire, Géographie',
          'EA' => 'Chant, Poésie, Dessin, Conte, Couture, Atelier, Art dramatique',
          _ => 'facultatif',
        };
        rows = <Widget>[
          _grid2(<Widget>[_text('Fn°', 'fn'), _text('SA N°', 'san')]),
          _grid2(<Widget>[
            _text('Séance N°', 'seance'),
            _text('Durée', 'duree'),
          ]),
          _text('Date', 'lessonDate'),
          _classDropdown(),
          _text('Sous-matière', 'matiereSpecifique', hint: hint),
          _text('THEME', 'theme'),
        ];
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(titreLabel,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
                color: HelmPalette.graphite900)),
        const SizedBox(height: 10),
        ...rows,
        _text('Titre', 'titre'),
      ],
    );
  }

  Widget _suggestionChips(List<String> suggestions, String key) {
    if (suggestions.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 5,
        runSpacing: 5,
        children: <Widget>[
          for (final String s in suggestions.take(10))
            InkWell(
              onTap: () =>
                  setState(() => _form[key] = s),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: (_form[key]?.toString() == s)
                      ? const Color(0xFFDBEAFE)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                      color: (_form[key]?.toString() == s)
                          ? const Color(0xFF93C5FD)
                          : HelmPalette.borderLight),
                ),
                child: Text(s,
                    style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.navy800)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _grid2(List<Widget> children) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (int i = 0; i < children.length; i++) ...<Widget>[
            Expanded(child: children[i]),
            if (i < children.length - 1) const SizedBox(width: 8),
          ],
        ],
      );

  // ═════════════════════════════════════════════════════════════════════════
  // I.bis — SECTION SPÉCIFIQUE PAR MATIÈRE (web SHEET_TYPE_CONFIG l.361-447)
  // ═════════════════════════════════════════════════════════════════════════

  Widget _primaireIbis(String sheetType) {
    switch (sheetType) {
      case 'MATH':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('I.bis- Phases préparatoires'),
            _rich('Calcule à brûle pourpoint', 'ibis_1'),
            _rich('Comptage/Décomptage ou table de multiplication', 'ibis_2'),
            _rich(
                'Cadran opératoire (en rapport avec les opérations étudiées)',
                'ibis_3'),
            _rich('Calcul mental', 'ibis_4'),
            _rich('Deux problèmes à résoudre mentalement', 'ibis_5'),
            _obsBox('Phases préparatoires', _dirObs('phase_preparatoire')),
          ],
        );
      case 'FRANCAIS':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('I.bis- Exercice structural'),
            _grid2(<Widget>[
              _text('Unité N°', 'ibis_1'),
              _text('Structure', 'ibis_2'),
            ]),
            _grid2(<Widget>[
              _text('Objectif', 'ibis_3'),
              _text('Fiche N°', 'ibis_4'),
            ]),
            _text('Durée (10 minutes)', 'ibis_5'),
            const SizedBox(height: 4),
            _richTable('Phase introductive',
                <String>['Enseignant', 'Enseignant'],
                <String>['phase_intro_ens1', 'phase_intro_ens2']),
            _richTable('Phase de systématisation',
                <String>['Enseignant', 'Apprenant'],
                <String>['phase_syst_ens', 'phase_syst_app']),
            _richTable(
                'Phase d\u2019application',
                <String>[
                  'Entrées Enseignant(e) ou élève',
                  'Structure Élève 1',
                  'Réduction Élève 2',
                ],
                <String>['app_col1', 'app_col2', 'app_col3']),
          ],
        );
      case 'EST':
      case 'ES':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('I.bis- Activités préliminaires'),
            _rich('Rappel de la leçon précédente', 'ibis_1'),
          ],
        );
      case 'EA':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('I.bis- Proposition de nouvelles acquisitions'),
            _rich('Annoncer l\u2019objet d\u2019apprentissage (titre du chant/dessin)',
                'ibis_1'),
            _rich('Pré-conception', 'ibis_2'),
          ],
        );
      case 'EPS':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('I.bis- Proposition de nouvelles acquisitions'),
            _rich(
                'Annoncer l\u2019objet d\u2019apprentissage (titre de l\u2019activité physique et sportive)',
                'ibis_1'),
            _rich('Pré-conception', 'ibis_2'),
          ],
        );
      default: // STANDARD
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sectionTitle('I.bis- Activités préliminaires'),
            _rich('Rappel de la leçon précédente', 'ibis_1'),
            _rich('Vocabulaire / notions nouvelles de la séance', 'ibis_2'),
          ],
        );
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // II- DÉROULEMENT — tableau N° | Consignes | Résultats attendus (web
  //     l.2546-2595) : lignes ajoutables/supprimables, cellules riches.
  // ═════════════════════════════════════════════════════════════════════════

  Widget _deroulementTable() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFCBD5E1)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const SizedBox(
                    width: 30,
                    child: Text('N°',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF334155))),
                  ),
                  const Expanded(
                    flex: 62,
                    child: Text('Consignes',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF334155))),
                  ),
                  const Expanded(
                    flex: 38,
                    child: Text('Résultats attendus',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF334155))),
                  ),
                  if (!_readOnly) const SizedBox(width: 34),
                ],
              ),
              if (_deroulement.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                      'Aucune ligne. Cliquez sur « Ajouter une ligne ».',
                      style: TextStyle(
                          fontSize: 10,
                          fontStyle: FontStyle.italic,
                          color: Color(0xFF94A3B8))),
                )
              else
                for (int i = 0; i < _deroulement.length; i++)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      SizedBox(
                        width: 30,
                        child: Text('${i + 1}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF64748B))),
                      ),
                      Expanded(
                        flex: 62,
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: PedaRichField(
                            label: '',
                            controller:
                                _deroulement[i]['cCons'] as TextEditingController,
                            minLines: 2,
                            maxLines: 8,
                            enabled: !_readOnly,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 38,
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: PedaRichField(
                            label: '',
                            controller:
                                _deroulement[i]['cRes'] as TextEditingController,
                            minLines: 2,
                            maxLines: 8,
                            enabled: !_readOnly,
                          ),
                        ),
                      ),
                      if (!_readOnly)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() {
                            (_deroulement[i]['cCons'] as TextEditingController)
                                .dispose();
                            (_deroulement[i]['cRes'] as TextEditingController)
                                .dispose();
                            _deroulement.removeAt(i);
                          }),
                          icon: const Icon(Icons.delete_outline_rounded,
                              size: 16, color: Color(0xFFE11D48)),
                        ),
                    ],
                  ),
            ],
          ),
        ),
        if (!_readOnly)
          Align(
            alignment: Alignment.centerLeft,
            child: PedaButton(
              label: 'Ajouter une ligne',
              icon: Icons.add_rounded,
              small: true,
              bg: const Color(0xFFF1F5F9),
              fg: HelmPalette.navy800,
              onPressed: () => setState(() => _deroulement.add(
                  <String, dynamic>{
                    'consignes': '',
                    'resultats': '',
                    'cCons': TextEditingController(),
                    'cRes': TextEditingController(),
                  })),
            ),
          ),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // DOCUMENT MATERNELLE (web l.1565-2118)
  // ═════════════════════════════════════════════════════════════════════════

  static const List<String> _romans = <String>['I', 'II', 'III', 'IV', 'V'];

  void _onMatiereSelected(String? subjectName) {
    final match = pedaResolveDomaineForMatiere(subjectName);
    setState(() {
      _maternelle['_matiere'] = subjectName ?? '';
      if (match != null) {
        // ⭐ Web l.1666-1717 : auto-remplissage du n° romain du domaine +
        //    bascule DOMAINE_2 pour « Expression corporelle » (domaine II).
        _maternelle['domainNumber'] = _romans[match.number - 1];
        _maternelle['domaineDu'] = match.columnLabel;
        _form['sheetType'] = match.number == 2 ? 'DOMAINE_2' : 'DOMAINE';
      }
    });
  }

  Widget _mText(String label, String key, {String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: PedaField(
          label: label,
          controller: m(key),
          hint: hint,
          enabled: !_readOnly,
        ),
      );

  Widget _mRich(String label, String key, {int minLines = 2, int maxLines = 6}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: PedaRichField(
          label: label,
          controller: m(key),
          minLines: minLines,
          maxLines: maxLines,
          enabled: !_readOnly,
        ),
      );

  Widget _maternelleDocument() {
    final bool d2 = (_form['sheetType']?.toString() ?? '') == 'DOMAINE_2';
    final List<Map<String, dynamic>> subjects = widget.subjectsAvail;
    final String currentMatiere =
        _maternelle['_matiere']?.toString() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // En-tête ÉCOLE MATERNELLE (web l.1656-1661).
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: <Widget>[
              const Text('ÉCOLE MATERNELLE',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                      color: Colors.white)),
              const SizedBox(height: 2),
              Text(
                'Fiche pédagogique — '
                '${d2 ? 'DOMAINE 2' : 'DOMAINE'} · '
                '${_form['className']?.toString() ?? '—'}',
                style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withOpacity(0.8)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (subjects.isEmpty)
          const PedaBanner(
            text: 'Aucune matière configurée pour cette classe — l\u2019'
                'administration doit d\u2019abord paramétrer les matières.',
            bg: const Color(0xFFFFFBEB),
            fg: const Color(0xFF92400E),
            icon: Icons.info_outline_rounded,
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PedaDropdown(
              label: 'Matière / Domaine d\u2019activité',
              value: currentMatiere.isEmpty ? null : currentMatiere,
              items: <(String, String)>[
                for (final Map<String, dynamic> s in subjects)
                  (s['subjectName']?.toString() ?? s['name']?.toString() ?? '',
                   s['subjectName']?.toString() ?? s['name']?.toString() ?? ''),
              ],
              onChanged: _onMatiereSelected,
              enabled: !_readOnly,
            ),
          ),
        _classDropdown(),
        _mText('FICHE DE :', 'ficheDe',
            hint: 'Nom de l\u2019enseignante'),
        const SizedBox(height: 4),
        Row(
          children: <Widget>[
            PedaStatusBadge(
              label: 'DOMAINE',
              bg: const Color(0xFFE0E7FF),
              fg: const Color(0xFF3730A3),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: d2
                  ? const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Text('II',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite900)))
                  : PedaField(
                      label: 'N° du domaine (à renseigner)',
                      controller: m('domainNumber'),
                      enabled: !_readOnly,
                    ),
            ),
          ],
        ),
        _mText('Domaine du :', 'domaineDu'),
        _grid2(<Widget>[
          _mText('Composante :', 'composante'),
          _mText('Sous-composante :', 'sousComposante'),
        ]),
        _grid2(<Widget>[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PedaField(
              label: 'Date :',
              controller: c('lessonDate'),
              enabled: !_readOnly,
            ),
          ),
          Row(
            children: <Widget>[
              PedaStatusBadge(
                label: d2 ? 'ACTIVITÉ D\u2019APPRENTISSAGE' : 'ACTIVITÉS D\u2019APPRENTISSAGE',
                bg: const Color(0xFFCCFBF1),
                fg: const Color(0xFF115E59),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: PedaField(
                  label: 'N°',
                  controller: m('activiteNumero'),
                  enabled: !_readOnly,
                ),
              ),
            ],
          ),
        ]),
        _sectionTitle('Champs de la fiche',
            color: HelmPalette.graphite700),
        _mText('Thème :', 'theme'),
        _mText('Titre :', 'titre'),
        _mText('Section :', 'section'),
        _mText('Durée :', 'duree'),
        _mText(d2 ? 'Matériels :' : 'Matériel :', 'materiel'),
        _mRich('Compétence :', 'competence'),
        _mRich(d2 ? 'Capacités :' : 'Capacité :', 'capacite'),
        _mRich('Habilités :', 'habiletes'),
        _mRich('Stratégies D\u2019ens/Apprent/Eval :', 'strategies'),
        _sectionTitle('DÉROULEMENT'),
        if (!d2) ...<Widget>[
          // DOMAINE — 3 lignes × Consignes/Résultats (web l.1883-1910).
          _mRichTable3(),
        ] else ...<Widget>[
          // DOMAINE_2 — tableau 5 colonnes (web l.1843-1875).
          _der5Table(),
          const SizedBox(height: 8),
          _sectionTitle('INTRODUCTION'),
          _mRich('Mise en situation', 'intro.miseEnSituation', minLines: 3),
          _mRich('Prise en compte des acquis antérieurs',
              'intro.acquisAnterieurs', minLines: 3),
          _mRich('Annonce de l\u2019apprentissage du jour',
              'intro.annonceApprentissage', minLines: 3),
        ],
        _sectionTitle('RÉALISATION — Construction de nouveaux savoirs'),
        _mRich('Réalisation', 'realisation', minLines: 4, maxLines: 10),
        if (d2) ...<Widget>[
          _mRich('Situation problème :', 'situationProbleme'),
          _mRich('Question de compréhension :', 'questionComprehension'),
          _mRich('Activité n° 1', 'activites.a1'),
          _mText('NB :', 'activites.nb2'),
          _mRich('Activité n° 2', 'activites.a2'),
          _mText('NB :', 'activites.nb3'),
          _mRich('Activité n° 3', 'activites.a3'),
        ],
        _sectionTitle('RETOUR ET PROJECTION'),
        _mRich('Retour :', 'retour'),
        _mRich('Evaluation :', 'evaluation'),
        _mRich('Connexion :', 'connexion'),
        _mRich('Projection :', 'projection'),
        _sectionTitle('RANGEMENT'),
        _mRich('Rangement', 'rangement'),
        _mText('Notes personnelles :', 'notesPersonnelles'),
        _sectionTitle('IV- Retenons', color: const Color(0xFFB45309)),
        _rich('La leçon à retenir de la séance…', 'retenons',
            minLines: 4, maxLines: 10),
        _obsBox('Réalisations', _dirObs('realisation')),
        _obsBox('Rangement', _dirObs('rangement')),
        _obsBox('Générale',
            pedaHtmlToPlain(_form['directorObservation']?.toString() ?? '')),
      ],
    );
  }

  /// DÉROULEMENT DOMAINE : bandeau INTRODUCTION + 3 lignes ×
  /// (Consignes 62% | Résultats Attendus 38%) — miroir deroulementIntro.
  final Map<String, TextEditingController> _d3Ctrl =
      <String, TextEditingController>{};

  TextEditingController _d3(String section, String field) {
    final String k = '$section.$field';
    return _d3Ctrl.putIfAbsent(k, () {
      final dynamic v =
          (_maternelle['deroulementIntro'] as Map<String, dynamic>?)?[section];
      final String text = v is Map<String, dynamic>
          ? pedaHtmlToPlain(v[field]?.toString() ?? '')
          : '';
      return TextEditingController(text: text);
    });
  }

  Widget _mRichTable3() {
    final List<(String, String)> rows = <(String, String)>[
      ('Mise en situation :', 'miseEnSituation'),
      ('Prise en compte des acquis antérieurs :', 'acquisAnterieurs'),
      ('Annonce de l\u2019apprentissage du jour :', 'annonceApprentissage'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFFE0E7FF),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: const Text('INTRODUCTION',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF3730A3))),
        ),
        for (final (String, String) r in rows) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 2),
            child: Text(r.$1,
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite700)),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: PedaRichField(
              label: '',
              controller: _d3(r.$2, 'consignes'),
              minLines: 2,
              maxLines: 6,
              enabled: !_readOnly,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: PedaRichField(
              label: 'Résultats attendus',
              controller: _d3(r.$2, 'resultats'),
              minLines: 2,
              maxLines: 6,
              enabled: !_readOnly,
            ),
          ),
        ],
      ],
    );
  }

  /// DÉROULEMENT DOMAINE_2 : tableau 5 colonnes Plan | Durée | Description
  /// des activités | Formation Evolution | Dosage — lignes ajoutables.
  Widget _der5Table() {
    final List<Map<String, String>> rows =
        (_maternelle['der5'] as List<Map<String, String>>?) ??
            <Map<String, String>>[];
    const List<String> cols = <String>[
      'Plan', 'Durée', 'Description des activités', 'Formation Evolution', 'Dosage'
    ];
    void ensure() {
      _maternelle['der5'] = rows;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
          // ⭐ 2026-12-17 — UN SEUL niveau de ZoomableTable : le double
          //    imbriquement (erreur de la passe zoom 1.0.95) posait l'enfant
          //    sous des contraintes infinies → fiche maternelle blanche.
          ZoomableTable(  // ⭐ pinch-zoom
            child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(children: <Widget>[
                for (final String h in cols)
                  Container(
                    width: 130,
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      border:
                          Border.all(color: const Color(0xFFCBD5E1), width: 0.6),
                    ),
                    child: Text(h,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 8,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF334155))),
                  ),
                if (!_readOnly) const SizedBox(width: 34),
              ]),
              for (int i = 0; i < rows.length; i++)
                Row(children: <Widget>[
                  for (int j = 0; j < cols.length; j++)
                    Container(
                      width: 130,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: const Color(0xFFCBD5E1), width: 0.6),
                      ),
                      child: TextFormField(
                        initialValue: rows[i][cols[j]] ?? '',
                        enabled: !_readOnly,
                        style: const TextStyle(fontSize: 10.5),
                        decoration: const InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                        ),
                        onChanged: (String v) {
                          rows[i][cols[j]] = v;
                          ensure();
                        },
                      ),
                    ),
                  if (!_readOnly)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() {
                        rows.removeAt(i);
                        ensure();
                      }),
                      icon: const Icon(Icons.delete_outline_rounded,
                          size: 16, color: Color(0xFFE11D48)),
                    ),
                ]),
            ],
          ),
        ),
          ),
        if (!_readOnly)
          Align(
            alignment: Alignment.centerLeft,
            child: PedaButton(
              label: 'Ajouter une ligne',
              icon: Icons.add_rounded,
              small: true,
              bg: const Color(0xFFF1F5F9),
              fg: HelmPalette.navy800,
              onPressed: () => setState(() {
                rows.add(<String, String>{
                  for (final String h in cols) h: '',
                });
                ensure();
              }),
            ),
          ),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // SAUVEGARDE — payload = contrat web EXACT (createPedagogicalFiche
  // fieldMap backend) + anti-vide web (l.1144-1184).
  // ═════════════════════════════════════════════════════════════════════════

  /// Clés NUMÉRIQUES du payload (effectifs web).
  static const Set<String> _ficheNumKeys = <String>{
    'boysCount', 'girlsCount', 'totalStudents',
    'boysPresent', 'girlsPresent', 'totalPresent',
    'boysAbsent', 'girlsAbsent', 'totalAbsent',
  };

  Map<String, dynamic> _buildPayload() {
    final Map<String, dynamic> body = <String, dynamic>{};
    // ⭐ Zones riches → HTML (lisible par le RichTextEditor web) ; zones texte
    // → brut ; effectifs → nombres. Whitelist stricte = contrat web exact
    // (fieldMap createPedagogicalFiche / allowedFields updatePedagogicalFiche).
    for (final String k in _ficheRichKeys) {
      body[k] = pedaPlainToHtmlRich(c(k).text.trim());
    }
    for (final String k in _ficheTextKeys) {
      body[k] = c(k).text.trim();
    }
    for (final String k in _ficheNumKeys) {
      body[k] = num.tryParse('${_form[k] ?? 0}') ?? 0;
    }
    // Round-trip des retours directeur (jamais édités côté enseignant).
    body['directorObservation'] =
        widget.existing?['directorObservation']?.toString() ?? '';
    body['rejectionReason'] =
        widget.existing?['rejectionReason']?.toString() ?? '';
    // Déroulement = ARRAY JSONB {etape, consignes, resultats}.
    body['deroulement'] = <Map<String, dynamic>>[
      for (int i = 0; i < _deroulement.length; i++)
        <String, dynamic>{
          'etape': i + 1,
          'consignes': pedaPlainToHtmlRich(
              (_deroulement[i]['cCons'] as TextEditingController).text.trim()),
          'resultats': pedaPlainToHtmlRich(
              (_deroulement[i]['cRes'] as TextEditingController).text.trim()),
        },
    ];
    // Statut inchangé (la soumission passe par POST /submit).
    body['status'] = _status;
    if (_isMaternelleFiche) {
      // ⭐ Miroir maternelle (web l.1197-1202) : titre/duree/competence +
      // maternelleContent (JSONB).
      final Map<String, dynamic> mat = <String, dynamic>{};
      String mHtml(String key) =>
          pedaPlainToHtmlRich(m(key).text.trim());
      String mPlain(String key) => m(key).text.trim();
      mat['ficheDe'] = mPlain('ficheDe');
      mat['domainNumber'] = mPlain('domainNumber');
      mat['domaineDu'] = mPlain('domaineDu');
      mat['composante'] = mPlain('composante');
      mat['sousComposante'] = mPlain('sousComposante');
      mat['activiteNumero'] = mPlain('activiteNumero');
      mat['theme'] = mPlain('theme');
      mat['titre'] = mPlain('titre');
      mat['section'] = mPlain('section');
      mat['duree'] = mPlain('duree');
      mat['materiel'] = mPlain('materiel');
      mat['competence'] = mHtml('competence');
      mat['capacite'] = mHtml('capacite');
      mat['habiletes'] = mHtml('habiletes');
      mat['strategies'] = mHtml('strategies');
      mat['der5'] = <Map<String, String>>[
        for (final Map<String, String> r
            in (_maternelle['der5'] as List<Map<String, String>>?) ??
                const <Map<String, String>>[])
          Map<String, String>.from(r),
      ];
      mat['deroulementIntro'] = <String, dynamic>{
        for (final String k
            in const <String>['miseEnSituation', 'acquisAnterieurs', 'annonceApprentissage'])
          k: <String, String>{
            'consignes':
                pedaPlainToHtmlRich(_d3(k, 'consignes').text.trim()),
            'resultats':
                pedaPlainToHtmlRich(_d3(k, 'resultats').text.trim()),
          },
      };
      mat['intro'] = <String, String>{
        'miseEnSituation': mHtml('intro.miseEnSituation'),
        'acquisAnterieurs': mHtml('intro.acquisAnterieurs'),
        'annonceApprentissage': mHtml('intro.annonceApprentissage'),
      };
      mat['realisation'] = mHtml('realisation');
      mat['situationProbleme'] = mHtml('situationProbleme');
      mat['questionComprehension'] = mHtml('questionComprehension');
      mat['activites'] = <String, String>{
        'a1': mHtml('activites.a1'),
        'nb2': mPlain('activites.nb2'),
        'a2': mHtml('activites.a2'),
        'nb3': mPlain('activites.nb3'),
        'a3': mHtml('activites.a3'),
      };
      mat['retour'] = mHtml('retour');
      mat['evaluation'] = mHtml('evaluation');
      mat['connexion'] = mHtml('connexion');
      mat['projection'] = mHtml('projection');
      mat['rangement'] = mHtml('rangement');
      mat['notesPersonnelles'] = mPlain('notesPersonnelles');

      body['maternelleContent'] = mat;
      if (mat['titre']!.toString().trim().isNotEmpty) {
        body['titre'] = mat['titre'];
      }
      if (mat['duree']!.toString().trim().isNotEmpty) {
        body['duree'] = mat['duree'];
      }
      body['competence'] = mat['competence'];
    }
    return body;
  }

  /// Anti-vide web (l.1144-1184) : « aucun contenu à enregistrer ».
  bool _formVide() {
    for (final String k in _ficheRichKeys) {
      if (c(k).text.trim().isNotEmpty) return false;
    }
    for (final String k in _ficheTextKeys) {
      if (k == 'lessonDate' || k == 'className' || k == 'cours') continue;
      if (c(k).text.trim().isNotEmpty) return false;
    }
    if (_deroulement.isNotEmpty) return false;
    if (_isMaternelleFiche) {
      for (final TextEditingController t in _mCtrl.values) {
        if (t.text.trim().isNotEmpty) return false;
      }
    }
    return true;
  }

  Future<void> _save() async {
    final String? classId = _form['classId']?.toString();
    final String sheetType = _form['sheetType']?.toString() ?? '';
    if (classId == null || classId.isEmpty || sheetType.isEmpty) {
      pedaToast(context, 'Veuillez sélectionner une classe et un type de fiche',
          error: true);
      return;
    }
    if (_formVide()) {
      pedaToast(context, 'Aucun contenu à enregistrer…', error: true);
      return;
    }
    setState(() => _saving = true);
    widget.setBusy(true);
    try {
      final Map<String, dynamic> body = _buildPayload();
      if (widget.existing == null) {
        // Création — web l.1190-1203.
        await widget.api.createFiche(<String, dynamic>{
          ...body,
          'academicYearId': widget.yearId,
          'teacherId': widget.teacherId,
          'classId': classId,
          if (widget.journalId != null) 'cahierJournalId': widget.journalId,
        });
        if (mounted) pedaToast(context, '✅ Fiche créée');
      } else {
        // Mise à jour — web l.1190-1203.
        await widget.api.updateFiche(
            widget.existing!['id']?.toString() ?? '', body);
        if (mounted) pedaToast(context, '✅ Fiche mise à jour');
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      widget.setBusy(false);
      if (mounted) setState(() => _saving = false);
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-16 — VISIONNEUSES DU CATALOGUE (parité CahierJournalViewer web) :
//    lecture-seule, mêmes contenus que la grille d'édition.
// ═══════════════════════════════════════════════════════════════════════════

/// Visionneuse « Cahier journal » — en-tête document + grille jour × matières
/// (entries {jour: {colonne: html}}), observations + signatures.
class _CatalogueJournalViewer extends StatelessWidget {
  const _CatalogueJournalViewer({required this.journal});

  final Map<String, dynamic> journal;

  static const List<String> _kDays = <String>[
    'LUNDI', 'MARDI', 'MERCREDI', 'JEUDI', 'VENDREDI', 'SAMEDI', 'DIMANCHE',
  ];

  /// Cellules d'un jour → widgets (colonne matière + contenu HTML).
  List<Widget> _cellsFor(dynamic raw) {
    if (raw is! Map<String, dynamic> || raw.isEmpty) {
      return <Widget>[
        const Text('Aucun contenu ce jour-là.',
            style: TextStyle(
                fontSize: 9.5,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500)),
      ];
    }
    return <Widget>[
      for (final String col in raw.keys)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                col,
                style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.navy700),
              ),
              const SizedBox(height: 3),
              PedaHtmlText(html: raw[col]?.toString() ?? ''),
            ],
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic> entries = journal['entries'] is Map<String, dynamic>
        ? journal['entries'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final List<String> days = entries.keys
        .where((String k) => !k.startsWith('__'))
        .toList()
      ..sort((String a, String b) =>
          _kDays.indexOf(a.toUpperCase()) -
          _kDays.indexOf(b.toUpperCase()));
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        Text(
          'CAHIER JOURNAL — ${journal['className'] ?? journal['class']?['name'] ?? '—'}',
          style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.6,
              color: HelmPalette.graphite900),
        ),
        Text(
          'Nom de la classe : ${journal['className'] ?? '—'}'
          ' · Statut : ${journal['status'] ?? 'Brouillon'}',
          style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF334155)),
        ),
        if ((journal['weekStartDate'] ?? '').toString().isNotEmpty)
          Text(
            'Semaine du ${pedaDate((journal['weekStartDate'] ?? '').toString())}'
            '${(journal['weekEndDate'] ?? '').toString().isNotEmpty ? ' au ${pedaDate((journal['weekEndDate'] ?? '').toString())}' : ''}',
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
        const SizedBox(height: 12),
        if (entries.isEmpty)
          const PedaEmptyState(
            message: 'Ce cahier journal ne contient aucun contenu.',
            icon: Icons.info_outline_rounded,
          )
        else
          for (final String day in days)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    decoration: const BoxDecoration(
                      color: Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(10),
                        topRight: Radius.circular(10),
                      ),
                    ),
                    child: Text(
                      day.toUpperCase(),
                      style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite700),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: _cellsFor(entries[day]),
                    ),
                  ),
                ],
              ),
            ),
        if ((journal['observations'] ?? '').toString().isNotEmpty) ...<Widget>[
          const Text('OBSERVATIONS',
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.graphite500)),
          const SizedBox(height: 4),
          PedaHtmlText(html: (journal['observations'] ?? '').toString()),
        ],
        if ((journal['directorObservation'] ?? '').toString().isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Text('Observation du Directeur',
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  color: const Color(0xFF9F1239))),
          const SizedBox(height: 4),
          PedaHtmlText(
              html: (journal['directorObservation'] ?? '').toString()),
        ],
      ],
    );
  }
}

/// Visionneuse « Fiche pédagogique » — en-tête par type + sections
/// I / I.bis / II (tableau) / III / IV + maternelle, lecture-seule.
class _CatalogueFicheViewer extends StatelessWidget {
  const _CatalogueFicheViewer({required this.fiche});

  final Map<String, dynamic> fiche;

  Widget _section(String title, String? html) {
    if ((html ?? '').trim().isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title,
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                color: HelmPalette.navy700)),
        const SizedBox(height: 4),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: PedaHtmlText(html: html),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic> maternelle =
        fiche['maternelle'] is Map<String, dynamic>
            ? fiche['maternelle'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final List<Map<String, dynamic>> deroulement =
        fiche['deroulement'] is List
            ? (fiche['deroulement'] as List)
                .whereType<Map<String, dynamic>>()
                .toList()
            : const <Map<String, dynamic>>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        Text(
          '${fiche['sheetType'] == 'MATH' ? 'FICHE DE MATHÉMATIQUE' : fiche['sheetType'] == 'FRANCAIS' ? 'FICHE DE FRANÇAIS' : fiche['sheetType'] == 'DOMAINE' || fiche['sheetType'] == 'DOMAINE_2' ? 'ÉCOLE MATERNELLE — Fiche pédagogique' : 'FICHE PÉDAGOGIQUE'}',
          style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.6,
              color: HelmPalette.graphite900),
        ),
        Text(
          'Titre : ${fiche['titre'] ?? fiche['title'] ?? '—'}'
          ' · Statut : ${fiche['status'] ?? 'Brouillon'}'
          '${(fiche['className'] ?? '').toString().isNotEmpty ? ' · Classe : ${fiche['className']}' : ''}',
          style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF334155)),
        ),
        const SizedBox(height: 12),
        _section('I- Éléments de planification',
            'Compétences disciplinaires : ${fiche['competencesDisciplinaires'] ?? ''}\n'
            'Compétences transversales : ${fiche['competencesTransversales'] ?? ''}\n'
            'Compétences transdisciplinaires : ${fiche['competencesTransdisciplinaires'] ?? ''}\n'
            'Connaissances et techniques : ${fiche['connaissancesTechniques'] ?? ''}\n'
            "Stratégie objet d'apprentissage : ${fiche['strategieObjet'] ?? ''}\n"
            "Stratégie d'enseignement/apprentissage/évaluation : ${fiche['strategieEns'] ?? ''}\n"
            'Matériel : ${fiche['evaluation'] ?? ''}'),
        if (maternelle.isNotEmpty) ...<Widget>[
          _section('Domaine du / Composante',
              'Domaine du : ${maternelle['domaineDu'] ?? ''}\n'
              'Composante : ${maternelle['composante'] ?? ''}\n'
              'Sous-composante : ${maternelle['sousComposante'] ?? ''}\n'
              'Section : ${maternelle['section'] ?? ''} · Durée : ${maternelle['duree'] ?? ''}'),
          _section('Champs de la fiche',
              'Thème : ${maternelle['theme'] ?? ''}\nTitre : ${maternelle['titre'] ?? ''}\n'
              'Compétence : ${maternelle['competence'] ?? ''}\nCapacités : ${maternelle['capacites'] ?? ''}'),
        ],
        if (deroulement.isNotEmpty) ...<Widget>[
          const Text('II- Déroulement',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.navy700)),
          const SizedBox(height: 4),
          for (int i = 0; i < deroulement.length; i++)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('${i + 1}. ${deroulement[i]['etape'] ?? ''}',
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite900)),
                  const SizedBox(height: 3),
                  PedaHtmlText(html: deroulement[i]['consignes']?.toString() ?? ''),
                  if ((deroulement[i]['resultats'] ?? '').toString().isNotEmpty)
                    PedaHtmlText(
                        html:
                            '→ ${deroulement[i]['resultats']?.toString() ?? ''}'),
                ],
              ),
            ),
          const SizedBox(height: 4),
        ],
        _section('III- Retour et projection',
            'Objectivation : ${fiche['objectivation'] ?? ''} / ${fiche['objectivationResultat'] ?? ''}\n'
            'Évaluation : ${fiche['evalRetour'] ?? ''} / ${fiche['evalRetourResultat'] ?? ''}\n'
            'Projection : ${fiche['projection'] ?? ''} / ${fiche['projectionResultat'] ?? ''}'),
        _section('IV- Retenons', fiche['retenons']?.toString()),
        if ((fiche['directorObservation'] ?? fiche['observationDirecteur'] ?? '')
            .toString()
            .isNotEmpty) ...<Widget>[
          Text('Observation générale du Directeur',
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  color: const Color(0xFF9F1239))),
          const SizedBox(height: 4),
          PedaHtmlText(
              html: (fiche['directorObservation'] ??
                      fiche['observationDirecteur'] ??
                      '')
                  .toString()),
        ],
        if ((fiche['rejectionReason'] ?? '').toString().isNotEmpty) ...<Widget>[
          Text('Motif du rejet',
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  color: const Color(0xFF9F1239))),
          const SizedBox(height: 4),
          PedaHtmlText(html: (fiche['rejectionReason'] ?? '').toString()),
        ],
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-16 — EXTRACTION IA DES FICHES (parité FicheAiExtractionModal.tsx)
//    POST /pedagogy-space/fiches/extract-ai {sheetType, level, className,
//    matiereSpecifique, domainNumber, images[dataUrl]} → jobId (async) →
//    polling GET /extract-ai/{jobId} toutes les 2,5 s (max 5 min) →
//    {status:'done', fields} → prévisualisation → « Appliquer au formulaire ».
// ═══════════════════════════════════════════════════════════════════════════

class _FicheAiExtractSheet extends StatefulWidget {
  const _FicheAiExtractSheet({
    required this.api,
    required this.sheetType,
    required this.isMaternelle,
    required this.className,
    required this.matiereSpecifique,
    required this.domainNumber,
  });

  final PedagogyApi2 api;
  final String sheetType;
  final bool isMaternelle;
  final String className;
  final String matiereSpecifique;
  final String domainNumber;

  @override
  State<_FicheAiExtractSheet> createState() => _FicheAiExtractSheetState();
}

class _FicheAiExtractSheetState extends State<_FicheAiExtractSheet> {
  final List<({String name, String dataUrl})> _images =
      <({String name, String dataUrl})>[];
  bool _extracting = false;
  int _elapsedSec = 0;
  String? _error;
  List<MapEntry<String, String>>? _preview;
  Map<String, dynamic>? _rawFields;
  Timer? _ticker;

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _pickImages() async {
    try {
      final ImagePicker picker = ImagePicker();
      final List<XFile> picked = await picker.pickMultiImage(imageQuality: 80);
      if (picked.isEmpty) return;
      final List<({String name, String dataUrl})> next =
          <({String name, String dataUrl})>[];
      for (final XFile x in picked.take(8)) {
        final String ext = x.name.contains('.')
            ? x.name.split('.').last.toLowerCase()
            : 'jpg';
        final String mime =
            ext == 'png' ? 'image/png' : ext == 'webp' ? 'image/webp' : 'image/jpeg';
        final List<int> bytes = await x.readAsBytes();
        next.add((
          name: x.name,
          dataUrl: 'data:$mime;base64,${base64Encode(bytes)}',
        ));
      }
      setState(() {
        _images.addAll(next.take(8 - _images.length));
        _error = null;
      });
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

  Future<void> _launch() async {
    if (_images.isEmpty) {
      setState(() => _error = 'Ajoutez au moins une capture de la fiche.');
      return;
    }
    setState(() {
      _extracting = true;
      _error = null;
      _preview = null;
      _rawFields = null;
      _elapsedSec = 0;
    });
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (mounted) setState(() => _elapsedSec = t.tick);
    });
    try {
      // ⭐ Contexte déclaré = prompt d'extraction dynamique côté backend.
      final Map<String, dynamic>? res = await widget.api
          .postRaw('/pedagogy-space/fiches/extract-ai', <String, dynamic>{
        'sheetType': widget.sheetType,
        'level': widget.isMaternelle ? 'Maternelle' : 'Primaire',
        'className': widget.className,
        'matiereSpecifique': widget.matiereSpecifique,
        'domainNumber': widget.domainNumber,
        'images': <String>[for (final img in _images) img.dataUrl],
      }).then((dynamic d) => d is Map<String, dynamic> ? d : null);
      if (!mounted) return;
      Map<String, dynamic> data = res ?? const <String, dynamic>{};
      final String inner = data['data'] is Map<String, dynamic>
          ? 'data'
          : '';
      if (inner.isNotEmpty) {
        data = (data['data'] as Map<String, dynamic>).cast<String, dynamic>();
      }
      final String? jobId = data['jobId']?.toString();
      if (data['fields'] is Map && (data['fields'] as Map).isNotEmpty) {
        // Mode synchrone (forward-compat web l.436-455).
        _finish(data);
        return;
      }
      if (jobId == null || jobId.isEmpty) {
        throw Exception(
            'Réponse inattendue du serveur (jobId manquant). Réessayez.');
      }
      // ── Polling du job (2,5 s, max ~5 min) — miroir web l.460-500 ──
      await Future.doWhile(() async {
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        if (!mounted) return false;
        try {
          final Map<String, dynamic>? j = await widget.api
              .getRaw('/pedagogy-space/fiches/extract-ai/$jobId',
                  const <String, dynamic>{})
              .then((dynamic d) => d is Map<String, dynamic> ? d : null);
          if (!mounted) return false;
          Map<String, dynamic> job = j ?? const <String, dynamic>{};
          if (job['data'] is Map<String, dynamic>) {
            job = (job['data'] as Map<String, dynamic>).cast<String, dynamic>();
          }
          final String status = job['status']?.toString() ?? '';
          if (status == 'done' && job['fields'] is Map) {
            _finish(job);
            return false;
          }
          if (status == 'error' || status == 'failed') {
            throw Exception(
                job['message']?.toString() ??
                    'L\'extraction IA a échoué. Réessayez.');
          }
        } catch (e) {
          if (!mounted) return false;
          setState(() {
            _extracting = false;
            _error = '$e';
          });
          _ticker?.cancel();
          return false;
        }
        if (_elapsedSec > 300) {
          setState(() {
            _extracting = false;
            _error =
                'Le modèle de vision IA n\'a pas répondu assez vite. Réessayez '
                'dans quelques instants — si le problème persiste, utilisez une '
                'capture unique, nette et bien cadrée.';
          });
          _ticker?.cancel();
          return false;
        }
        return true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _extracting = false;
        _error = '$e';
      });
      _ticker?.cancel();
    }
  }

  void _finish(Map<String, dynamic> data) {
    _ticker?.cancel();
    final Map<String, dynamic> fields =
        (data['fields'] as Map).cast<String, dynamic>();
    final List<MapEntry<String, String>> flat = <MapEntry<String, String>>[];
    fields.forEach((String key, dynamic value) {
      if (key == 'deroulement' || key == 'maternelle.der5') {
        if (value is List && value.isNotEmpty) {
          final String firstJson = jsonEncode(value.first);
          flat.add(MapEntry<String, String>(
              key,
              '${value.length} étape(s)/ligne(s) — ex: '
              '${firstJson.length > 120 ? firstJson.substring(0, 120) : firstJson}…'));
        }
      } else if (key == 'maternelle.deroulementIntro' && value is Map) {
        if ((value as Map).isNotEmpty) {
          flat.add(MapEntry<String, String>(
              key, '${value.keys.length} phase(s) d\'introduction remplies'));
        }
      } else {
        final String text = (value ?? '').toString().trim();
        if (text.isNotEmpty) flat.add(MapEntry<String, String>(key, text));
      }
    });
    setState(() {
      _extracting = false;
      if (flat.isEmpty) {
        _error = 'Aucun champ n\'a pu être extrait de ces captures. Essayez des '
            'images plus nettes et mieux cadrées.';
      } else {
        _preview = flat;
        _rawFields = fields;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        // ── Contexte déclaré (prompt dynamique) ──
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFFAF5FF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFDDD6FE)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Contexte de la fiche (le prompt d\'extraction est construit '
                'à partir de cette structure EXACTE) :',
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF5B21B6)),
              ),
              const SizedBox(height: 4),
              Text(
                'Niveau : ${widget.isMaternelle ? 'Maternelle' : 'Primaire'}'
                ' · Type : ${widget.sheetType}'
                '${widget.className.isNotEmpty ? ' · Classe : ${widget.className}' : ''}'
                '${widget.matiereSpecifique.isNotEmpty ? ' · Sous-matière : ${widget.matiereSpecifique}' : ''}'
                '${widget.domainNumber.isNotEmpty ? ' · Domaine : ${widget.domainNumber}' : ''}',
                style: const TextStyle(
                    fontSize: 10, color: Color(0xFF4C1D95)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // ── Captures ──
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                'Captures de la fiche (${_images.length}/8)',
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite700),
              ),
            ),
            PedaButton(
              label: 'Ajouter des captures',
              icon: Icons.add_photo_alternate_outlined,
              small: true,
              onPressed: _images.length >= 8 || _extracting
                  ? null
                  : _pickImages,
            ),
          ],
        ),
        if (_images.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          SizedBox(
            height: 92,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _images.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (BuildContext c, int i) => Stack(
                children: <Widget>[
                  Container(
                    width: 74,
                    height: 92,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border:
                          Border.all(color: HelmPalette.borderLight),
                    ),
                    child: pedaImageFromDataUrl(_images[i].dataUrl,
                        height: 92),
                  ),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: InkWell(
                      onTap: () => setState(() => _images.removeAt(i)),
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: const BoxDecoration(
                          color: Color(0xFFE11D48),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.close_rounded,
                            size: 10, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Center(
          child: PedaButton(
            label: _extracting
                ? 'Extraction en cours… (${_elapsedSec}s)'
                : 'Lancer l\'extraction IA',
            icon: Icons.auto_awesome_outlined,
            busy: _extracting,
            bg: const Color(0xFF7C3AED),
            onPressed: _extracting ? null : _launch,
          ),
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: 10),
          PedaBanner(
            text: _error!,
            bg: const Color(0xFFFFF1F2),
            fg: const Color(0xFF9F1239),
            icon: Icons.error_outline_rounded,
          ),
        ],
        if (_preview != null) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            '${_preview!.length} champ(s) extraits — vérifiez le contenu puis '
            'appliquez-le au formulaire :',
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                color: Color(0xFF047857)),
          ),
          const SizedBox(height: 6),
          for (final MapEntry<String, String> e in _preview!)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 5),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(e.key,
                      style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.navy700)),
                  const SizedBox(height: 2),
                  Text(
                    e.value,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite700),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Center(
            child: PedaButton(
              label: 'Appliquer au formulaire',
              icon: Icons.check_circle_outline_rounded,
              bg: const Color(0xFF0E9F6E),
              onPressed: () => Navigator.of(context).pop(_rawFields),
            ),
          ),
        ],
      ],
    );
  }
}

