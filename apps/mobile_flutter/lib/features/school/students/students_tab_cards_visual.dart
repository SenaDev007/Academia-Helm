import 'dart:math' as math;

import '../../../shared/format/name_format.dart';

import 'package:flutter/material.dart';

// ═══════════════════════════════════════════════════════════════════════════
// RENDU VISUEL DE LA CARTE SCOLAIRE — réplique 1:1 de `IdCardVisual.tsx`
// (web : apps/web-app/src/components/students/IdCardVisual.tsx).
//
//  • RECTO : bande continue dégradée (République + drapeau + ministère +
//    école [sigle si trop long] + slogan + logo), corps photo + champs
//    (Matricule / Nom / Prénom / Tuteur / Classe / Urgence), zone basse
//    100 % blanche : cachet circulaire à droite, signature manuscrite (ou
//    nom cursive du directeur), titre « Directeur(trice) », adresse/téléphone
//    en bas à gauche avec filet vertical de la couleur école.
//  • VERSO : bande « N° CARTE + CONDITIONS D'UTILISATION » (+ heures de
//    sortie maternelle), conditions à puces ■, contacts serrés, logo en
//    filigrane (opacité 0,08), footer dégradé diagonal (clip-path) avec
//    « Émise le / Expire le » + QR stylisé (aucune lib QR autorisée :
//    damier 7×7 au formula identique au fallback web `((i*11+5)%7)<4` +
//    coins type finder + matricule par-dessus).
//  • PALETTE : la carte suit la palette de marque de l'école (équivalent
//    des variables CSS --brand-* du web) via [brandPrimary]/[brandSecondary],
//    sinon `identity.cardPrimaryColor`, sinon #17348F / #29C2E8 (défauts web).
//    Contraste garanti : bandes assombries jusqu'à luminance ≤ 0,45 / 0,58
//    (même algorithme `darkenUntil` que le web).
//
// Format naturel web : 400 × 250 px (CR80). Toutes les dimensions sont
// proportionnelles à la largeur (1 u = 1 cqw web = largeur/100).
// Ce widget est PUR : aucun réseau, aucun provider — données injectées.
// ═══════════════════════════════════════════════════════════════════════════

/// Face affichée de la carte (recto = devant, verso = conditions/QR).
enum StudentsCardFace { recto, verso }

// ─────────────────────────────────────────────────────────────────────────────
// Modèles de données injectés (parse JSON tolérant, null-safe)
// ─────────────────────────────────────────────────────────────────────────────

/// Élève porté par la carte (interface `CardStudent` du web).
class StudentsCardsCardStudent {
  final String id;
  final String firstName;
  final String lastName;
  final String? matricule;
  final String? studentCode;
  final String? photoUrl;
  final String? dateOfBirth;
  final String? gender;
  final String? placeOfBirth;
  final String? nationality;
  final String? bloodType;

  const StudentsCardsCardStudent({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.matricule,
    this.studentCode,
    this.photoUrl,
    this.dateOfBirth,
    this.gender,
    this.placeOfBirth,
    this.nationality,
    this.bloodType,
  });

  factory StudentsCardsCardStudent.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> node = json;
    if (json['student'] is Map<String, dynamic>) {
      node = json['student'] as Map<String, dynamic>;
    }
    return StudentsCardsCardStudent(
      id: _s(node['id']) ?? '',
      firstName: _s(node['firstName']) ?? '',
      lastName: _s(node['lastName']) ?? '',
      matricule: _s(node['matricule']),
      studentCode: _s(node['studentCode']),
      photoUrl: _s(node['photoUrl']),
      dateOfBirth: _s(node['dateOfBirth']),
      gender: _s(node['gender']),
      placeOfBirth: _s(node['placeOfBirth']),
      nationality: _s(node['nationality']),
      bloodType: _s(node['bloodType']),
    );
  }

  /// Initiales « Nom+Prénom » (même règle que l'avatar web).
  String get initials {
    final String a = lastName.isNotEmpty ? lastName[0] : '?';
    final String b = firstName.isNotEmpty ? firstName[0] : '';
    return (a + b).toUpperCase();
  }
}

/// Parent / tuteur (interface `CardGuardian` du web).
class StudentsCardsGuardian {
  final String firstName;
  final String lastName;
  final String phone;
  final String address;
  final String? relationship;

  const StudentsCardsGuardian({
    required this.firstName,
    required this.lastName,
    required this.phone,
    required this.address,
    this.relationship,
  });

  factory StudentsCardsGuardian.fromJson(Map<String, dynamic> json) =>
      StudentsCardsGuardian(
        firstName: _s(json['firstName']) ?? '',
        lastName: _s(json['lastName']) ?? '',
        phone: _s(json['phone']) ?? '',
        address: _s(json['address']) ?? '',
        relationship: _s(json['relationship']),
      );

  String get fullName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);
}

/// Données d'une carte scolaire (interface `CardData` du web + champs
/// `(card as any)` réellement renvoyés par
/// GET /students/id-cards/grouped-by-class : qrPayload, qrHash, guardian,
/// levelCode, levelId).
class StudentsCardsCardData {
  final String id;
  final String cardNumber;
  final String? qrPayload;
  final String? qrHash;
  final String? generatedAt;
  final String? validUntil;
  final StudentsCardsCardStudent student;
  final StudentsCardsGuardian? guardian;
  final String className;
  final String levelName;
  final String? levelId;
  final String? levelCode;
  final String? academicYearName;

  /// Statuts portés par la carte réelle (`isActive` / `isRevoked` du web,
  /// renvoyés par GET /students/id-cards/grouped-by-class). Défauts = carte
  /// provisoire construite depuis GET /students (active, non révoquée).
  final bool isActive;
  final bool isRevoked;

  const StudentsCardsCardData({
    required this.id,
    required this.cardNumber,
    this.qrPayload,
    this.qrHash,
    this.generatedAt,
    this.validUntil,
    required this.student,
    this.guardian,
    required this.className,
    required this.levelName,
    this.levelId,
    this.levelCode,
    this.academicYearName,
    this.isActive = true,
    this.isRevoked = false,
  });
}

/// Signature + cachet + nom du directeur PAR NIVEAU scolaire
/// (GET /students/id-cards/director-seals?schoolLevelId=…).
class StudentsCardsSeals {
  final String? holderName;
  final String? signatureUrl;
  final String? stampUrl;

  const StudentsCardsSeals({this.holderName, this.signatureUrl, this.stampUrl});

  factory StudentsCardsSeals.fromJson(Map<String, dynamic> json) =>
      StudentsCardsSeals(
        holderName: _s(json['holderName']),
        signatureUrl: _s(json['signatureUrl']),
        stampUrl: _s(json['stampUrl']),
      );
}

/// Identité du tenant (interface `TenantInfo` du web) — lue sur
/// GET /settings/identity (mêmes clés, mêmes valeurs par défaut que le web).
class StudentsCardsIdentity {
  final String schoolName;
  final String slogan;
  final String logoText;
  final String address;
  final String city;
  final String phonePrimary;
  final String email;
  final String website;
  final String logoUrl;
  final String schoolAcronym;
  final String maternellePickupMorning;
  final String maternellePickupAfternoon;
  final bool maternelleSingleExit;
  final String maternelleSingleExitTime;
  final bool cardUseBrandPalette;
  final String cardPrimaryColor;
  final String? cardSecondaryColor;
  final bool cardShowQRCode;
  final bool cardShowPhoto;
  final bool cardShowGuardian;
  final bool cardShowEmergencyCall;
  final bool cardShowSchoolAddress;
  final String cardConditionsText;
  final String? directorName;
  final String? directorSignatureUrl;
  final String? stampUrl;

  const StudentsCardsIdentity({
    required this.schoolName,
    required this.slogan,
    required this.logoText,
    required this.address,
    required this.city,
    required this.phonePrimary,
    required this.email,
    required this.website,
    required this.logoUrl,
    required this.schoolAcronym,
    required this.maternellePickupMorning,
    required this.maternellePickupAfternoon,
    required this.maternelleSingleExit,
    required this.maternelleSingleExitTime,
    required this.cardUseBrandPalette,
    required this.cardPrimaryColor,
    this.cardSecondaryColor,
    required this.cardShowQRCode,
    required this.cardShowPhoto,
    required this.cardShowGuardian,
    required this.cardShowEmergencyCall,
    required this.cardShowSchoolAddress,
    required this.cardConditionsText,
    this.directorName,
    this.directorSignatureUrl,
    this.stampUrl,
  });

  factory StudentsCardsIdentity.fromJson(Map<String, dynamic> json) {
    // Valeurs par défaut = exactement celles du fetch web /settings/identity.
    const String kConditions =
        'Cette carte est strictement personnelle et incessible. À présenter à '
        'toute demande du personnel autorisé. Signaler toute perte ou vol à '
        'l\u2019administration.';
    return StudentsCardsIdentity(
      schoolName: _s(json['schoolName']) ?? _s(json['name']) ?? '',
      slogan: _s(json['slogan']) ?? '',
      logoText: _s(json['logoText']) ?? '',
      address: _s(json['address']) ?? '',
      city: _s(json['city']) ?? '',
      phonePrimary: _s(json['phonePrimary']) ?? _s(json['phone']) ?? '',
      email: _s(json['email']) ?? '',
      website: _s(json['website']) ?? '',
      logoUrl: _s(json['logoUrl']) ?? '',
      schoolAcronym: _s(json['schoolAcronym']) ?? '',
      maternellePickupMorning: _s(json['maternellePickupMorning']) ?? '12:00',
      maternellePickupAfternoon:
          _s(json['maternellePickupAfternoon']) ?? '16:30',
      maternelleSingleExit: json['maternelleSingleExit'] == true,
      maternelleSingleExitTime: _s(json['maternelleSingleExitTime']) ?? '15:30',
      cardUseBrandPalette: json['cardUseBrandPalette'] == null
          ? true
          : json['cardUseBrandPalette'] == true,
      cardPrimaryColor: _s(json['cardPrimaryColor']) ?? '#0D1F6E',
      cardSecondaryColor: _s(json['cardSecondaryColor']),
      cardShowQRCode:
          json['cardShowQRCode'] == null ? true : json['cardShowQRCode'] == true,
      cardShowPhoto:
          json['cardShowPhoto'] == null ? true : json['cardShowPhoto'] == true,
      cardShowGuardian: json['cardShowGuardian'] == null
          ? true
          : json['cardShowGuardian'] == true,
      cardShowEmergencyCall: json['cardShowEmergencyCall'] == null
          ? true
          : json['cardShowEmergencyCall'] == true,
      cardShowSchoolAddress: json['cardShowSchoolAddress'] == null
          ? true
          : json['cardShowSchoolAddress'] == true,
      cardConditionsText: _s(json['cardConditionsText']) ?? kConditions,
      directorName: _s(json['directorName']),
      directorSignatureUrl: _s(json['directorSignatureUrl']),
      stampUrl: _s(json['stampUrl']),
    );
  }

  /// Fusion avec les seals du niveau (équivalent `identityForLevel` web).
  StudentsCardsIdentity withSeals(StudentsCardsSeals? seals) =>
      StudentsCardsIdentity(
        schoolName: schoolName,
        slogan: slogan,
        logoText: logoText,
        address: address,
        city: city,
        phonePrimary: phonePrimary,
        email: email,
        website: website,
        logoUrl: logoUrl,
        schoolAcronym: schoolAcronym,
        maternellePickupMorning: maternellePickupMorning,
        maternellePickupAfternoon: maternellePickupAfternoon,
        maternelleSingleExit: maternelleSingleExit,
        maternelleSingleExitTime: maternelleSingleExitTime,
        cardUseBrandPalette: cardUseBrandPalette,
        cardPrimaryColor: cardPrimaryColor,
        cardSecondaryColor: cardSecondaryColor,
        cardShowQRCode: cardShowQRCode,
        cardShowPhoto: cardShowPhoto,
        cardShowGuardian: cardShowGuardian,
        cardShowEmergencyCall: cardShowEmergencyCall,
        cardShowSchoolAddress: cardShowSchoolAddress,
        cardConditionsText: cardConditionsText,
        directorName: seals?.holderName,
        directorSignatureUrl: seals?.signatureUrl,
        stampUrl: seals?.stampUrl,
      );

  /// Copie pour l'aperçu live du panneau « Paramétrage » (design édité).
  StudentsCardsIdentity copyWith({
    String? maternellePickupMorning,
    String? maternellePickupAfternoon,
    bool? maternelleSingleExit,
    String? maternelleSingleExitTime,
    bool? cardUseBrandPalette,
    String? cardPrimaryColor,
    bool? cardShowQRCode,
    bool? cardShowPhoto,
    bool? cardShowGuardian,
    bool? cardShowEmergencyCall,
    bool? cardShowSchoolAddress,
    String? cardConditionsText,
  }) {
    return StudentsCardsIdentity(
      schoolName: schoolName,
      slogan: slogan,
      logoText: logoText,
      address: address,
      city: city,
      phonePrimary: phonePrimary,
      email: email,
      website: website,
      logoUrl: logoUrl,
      schoolAcronym: schoolAcronym,
      maternellePickupMorning:
          maternellePickupMorning ?? this.maternellePickupMorning,
      maternellePickupAfternoon:
          maternellePickupAfternoon ?? this.maternellePickupAfternoon,
      maternelleSingleExit: maternelleSingleExit ?? this.maternelleSingleExit,
      maternelleSingleExitTime:
          maternelleSingleExitTime ?? this.maternelleSingleExitTime,
      cardUseBrandPalette: cardUseBrandPalette ?? this.cardUseBrandPalette,
      cardPrimaryColor: cardPrimaryColor ?? this.cardPrimaryColor,
      cardSecondaryColor: cardSecondaryColor,
      cardShowQRCode: cardShowQRCode ?? this.cardShowQRCode,
      cardShowPhoto: cardShowPhoto ?? this.cardShowPhoto,
      cardShowGuardian: cardShowGuardian ?? this.cardShowGuardian,
      cardShowEmergencyCall:
          cardShowEmergencyCall ?? this.cardShowEmergencyCall,
      cardShowSchoolAddress:
          cardShowSchoolAddress ?? this.cardShowSchoolAddress,
      cardConditionsText: cardConditionsText ?? this.cardConditionsText,
      directorName: directorName,
      directorSignatureUrl: directorSignatureUrl,
      stampUrl: stampUrl,
    );
  }

  /// Corps exact du PUT /settings/identity/card-settings (web
  /// `handleSaveSettings` — mêmes clés).
  Map<String, dynamic> toCardSettingsJson() => <String, dynamic>{
        'maternellePickupMorning': maternellePickupMorning,
        'maternellePickupAfternoon': maternellePickupAfternoon,
        'maternelleSingleExit': maternelleSingleExit,
        'maternelleSingleExitTime': maternelleSingleExitTime,
        'cardUseBrandPalette': cardUseBrandPalette,
        'cardPrimaryColor': cardPrimaryColor,
        'cardShowQRCode': cardShowQRCode,
        'cardShowPhoto': cardShowPhoto,
        'cardShowGuardian': cardShowGuardian,
        'cardShowEmergencyCall': cardShowEmergencyCall,
        'cardShowSchoolAddress': cardShowSchoolAddress,
        'cardConditionsText': cardConditionsText,
      };
}

// ─────────────────────────────────────────────────────────────────────────────
// Widget principal — `StudentsIdCardVisual`
// ─────────────────────────────────────────────────────────────────────────────

/// Rendu visuel d'une carte scolaire (recto ou verso) — réplique exacte du
/// design hybride web. Aucune logique réseau : images distantes via
/// `Image.network` avec `errorBuilder` (placeholders élégants, jamais
/// d'exception non gérée).
class StudentsIdCardVisual extends StatelessWidget {
  const StudentsIdCardVisual({
    super.key,
    required this.card,
    this.face = StudentsCardFace.recto,
    this.identity,
    this.brandPrimary,
    this.brandSecondary,
  });

  final StudentsCardsCardData card;
  final StudentsCardFace face;

  /// Identité école (avec seals du niveau déjà fusionnés par l'appelant).
  final StudentsCardsIdentity? identity;

  /// Palette de marque de l'école (équivalent web `--brand-primary/secondary`
  /// lu sur :root). Fournie par `tenantBrandingProvider` côté app.
  final Color? brandPrimary;
  final Color? brandSecondary;

  // Défauts couleur web (IdCardVisual.tsx) quand ni palette ni identity.
  static const Color _kDefaultPrimary = Color(0xFF17348F);
  static const Color _kDefaultSecondary = Color(0xFF29C2E8);

  static const String _kDefaultConditions =
      'Cette carte est strictement personnelle et incessible. À présenter à '
      'toute demande du personnel autorisé. Signaler toute perte ou vol à '
      'l\u2019administration.';

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double w = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 360;
        final double u = w / 100; // 1 u = 1 cqw web
        final double h = w * 250 / 400; // ratio CR80 web (400 × 250)
        return face == StudentsCardFace.recto
            ? _buildRecto(w, h, u)
            : _buildVerso(w, h, u);
      },
    );
  }

  // ── Données dérivées (mêmes fallbacks que le web) ─────────────────────────

  String get _schoolName {
    final String n = identity?.schoolName ?? '';
    return n.isNotEmpty ? n : 'Établissement Scolaire';
  }

  String get _slogan {
    final String s = identity?.slogan ?? '';
    return s.isNotEmpty ? s : 'Excellence • Discipline • Travail';
  }

  String get _logoText {
    final String explicit = identity?.logoText ?? '';
    if (explicit.isNotEmpty) return explicit;
    return _acronymOf(_schoolName) ?? 'AH';
  }

  String get _schoolAcronym {
    final String explicit = identity?.schoolAcronym ?? '';
    if (explicit.isNotEmpty) return explicit;
    return _acronymOf(_schoolName) ?? 'AH';
  }

  /// Initiales des 2 premiers mots > 2 lettres (règle web exacte).
  static String? _acronymOf(String schoolName) {
    final List<String> words = schoolName
        .split(RegExp(r'\s+'))
        .where((String w) => w.length > 2)
        .take(2)
        .toList();
    if (words.isEmpty) return null;
    final String out = words.map((String w) => w[0]).join().toUpperCase();
    return out.isEmpty ? null : out;
  }

  /// Nom affiché : sigle si le nom dépasse 26 caractères (règle web).
  String get _displaySchoolName {
    final String acronym = _schoolAcronym;
    if (_schoolName.length > 26 && acronym.length >= 2) return acronym;
    return _schoolName;
  }

  String get _schoolAddress {
    final List<String> parts = <String>[
      if ((identity?.address ?? '').isNotEmpty) identity!.address,
      if ((identity?.city ?? '').isNotEmpty) identity!.city,
    ];
    return parts.join(', ');
  }

  String get _conditionsText {
    final String t = identity?.cardConditionsText ?? '';
    return t.isNotEmpty ? t : _kDefaultConditions;
  }

  // ── Couleurs (palette de marque + contraste garanti, algo web) ────────────

  (Color, Color) _brandColors() {
    final bool useBrand = identity?.cardUseBrandPalette ?? true;
    Color basePrimary;
    Color baseSecondary;
    if (useBrand && brandPrimary != null) {
      basePrimary = brandPrimary!;
      baseSecondary = brandSecondary ?? _lighten(brandPrimary!, 18);
    } else {
      basePrimary = _tryHex(identity?.cardPrimaryColor) ?? _kDefaultPrimary;
      baseSecondary =
          _tryHex(identity?.cardSecondaryColor) ?? _kDefaultSecondary;
    }
    return (
      _darkenUntil(basePrimary, 0.45),
      _darkenUntil(baseSecondary, 0.58),
    );
  }

  // ── Palier de tutelle (maternelle / primaire / secondaire) ────────────────

  bool get _isMaternelle {
    final String lvl = (card.levelCode ?? '').toUpperCase();
    return lvl == 'MATERNELLE' || lvl == 'MAT';
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // RECTO
  // ═══════════════════════════════════════════════════════════════════════════
  Widget _buildRecto(double w, double h, double u) {
    final (Color primary, Color secondary) = _brandColors();
    final StudentsCardsGuardian? g = card.guardian;
    final String guardianName = g != null ? g.fullName : '—';
    final String guardianPhone = g?.phone.isNotEmpty ?? false ? g!.phone : '—';
    final _CountryDoc doc = _docHeaderFor(card.levelCode ?? '');
    final bool showAcronymSpacing = _displaySchoolName != _schoolName;

    return _cardShell(w, h, u, <Widget>[
      // ═══ HEADER (bande continue dégradée) ═══
      SizedBox(
        height: h * 0.28,
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[primary, secondary],
            ),
          ),
          padding: EdgeInsets.symmetric(horizontal: 1.6 * u),
          child: Row(
            children: <Widget>[
              _Flag(code: doc.code, width: 5.85 * u, height: 4.5 * u, u: u),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 0.5 * u),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        doc.republic,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 2.5 * u,
                          fontWeight: FontWeight.w800,
                          height: 1.05,
                          letterSpacing: 0.15 * u,
                        ),
                      ),
                      SizedBox(height: 0.5 * u),
                      Text(
                        doc.ministry,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.9),
                          fontSize: 1.25 * u,
                          height: 1.15,
                        ),
                      ),
                      SizedBox(height: 0.4 * u),
                      Text(
                        _displaySchoolName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 1.75 * u,
                          fontWeight: FontWeight.w700,
                          height: 1.1,
                          letterSpacing:
                              showAcronymSpacing ? 0.2 * u : 0.0,
                        ),
                      ),
                      Text(
                        _slogan,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.8),
                          fontSize: 1.15 * u,
                          fontStyle: FontStyle.italic,
                          height: 1.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _SchoolLogo(
                logoUrl: identity?.logoUrl ?? '',
                logoText: _logoText,
                primary: primary,
                size: 8 * u,
              ),
            ],
          ),
        ),
      ),

      // ═══ CORPS (photo + champs) ═══
      Expanded(
        child: Padding(
          padding: EdgeInsets.fromLTRB(4 * u, 3.5 * u, 4 * u, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (identity?.cardShowPhoto ?? true)
                _studentPhoto(u, primary),
              SizedBox(width: 3.5 * u),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _fieldRow(u, 'Matricule',
                        _nonEmpty(card.student.matricule) ??
                            _nonEmpty(card.student.studentCode) ??
                            '—'),
                    // ⭐ Standard national des noms — document officiel.
                    _fieldRow(u, 'Nom',
                        helmFormatLastName(card.student.lastName).isEmpty
                            ? '—'
                            : helmFormatLastName(card.student.lastName),
                        bold: true),
                    _fieldRow(u, 'Prénom',
                        helmFormatFirstName(card.student.firstName).isEmpty
                            ? '—'
                            : helmFormatFirstName(card.student.firstName),
                        bold: true),
                    if (identity?.cardShowGuardian ?? true)
                      _fieldRow(u, 'Tuteur', guardianName),
                    _fieldRow(u, 'Classe',
                        _nonEmpty(card.className) ?? '—'),
                    if (identity?.cardShowEmergencyCall ?? true)
                      _fieldRow(u, 'Urgence', guardianPhone,
                          emergency: true),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),

      // ═══ ZONE BASSE — 100 % blanche (adresse / cachet / signature) ═══
      // Ordre du Stack = ordre z du web (adresse z1 < cachet z2 < signature z3).
      if ((identity?.cardShowSchoolAddress ?? true) &&
          _schoolAddress.isNotEmpty)
        Positioned(
          left: 4 * u,
          bottom: 1.4 * u,
          child: Container(
            constraints: BoxConstraints(maxWidth: w * 0.5),
            padding: EdgeInsets.only(left: 1.2 * u),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: primary, width: 0.45 * u),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  _schoolAddress,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: const Color(0xFF1A1A2E),
                    fontSize: 1.9 * u,
                    height: 1.35,
                  ),
                ),
                if ((identity?.phonePrimary ?? '').isNotEmpty)
                  Text(
                    'Tél : ${identity!.phonePrimary}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: const Color(0xFF1A1A2E),
                      fontSize: 1.9 * u,
                      height: 1.35,
                    ),
                  ),
              ],
            ),
          ),
        ),
      if ((identity?.stampUrl ?? '').isNotEmpty)
        Positioned(
          right: 2 * u,
          bottom: 6.4 * u,
          child: Opacity(
            opacity: 0.94,
            child: SizedBox(
              width: 14 * u,
              height: 14 * u,
              child: Image.network(
                identity!.stampUrl!,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      Positioned(
        right: 2.6 * u,
        bottom: 1.2 * u,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            _directorSignature(u),
            Text(
              'Directeur(trice)',
              style: TextStyle(
                color: const Color(0xFF0F172A),
                fontSize: 2 * u,
                fontWeight: FontWeight.w800,
                height: 1.15,
                letterSpacing: 0.05 * u,
              ),
            ),
            if ((identity?.directorName ?? '').isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 36 * u),
                child: Text(
                  identity!.directorName!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: const Color(0xFF334155),
                    fontSize: 1.8 * u,
                    fontWeight: FontWeight.w600,
                    height: 1.15,
                  ),
                ),
              ),
          ],
        ),
      ),
    ]);
  }

  /// Signature manuscrite (image) sinon nom cursive sinon espace réservé.
  Widget _directorSignature(double u) {
    final String? sigUrl = identity?.directorSignatureUrl;
    final String? director = identity?.directorName;
    final double rightMargin =
        (identity?.stampUrl ?? '').isNotEmpty ? 15 * u : 0;
    if ((sigUrl ?? '').isNotEmpty) {
      return Padding(
        padding: EdgeInsets.only(right: rightMargin, bottom: 0.25 * u),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 26 * u),
          child: Image.network(
            sigUrl!,
            height: 6 * u,
            fit: BoxFit.contain,
            alignment: Alignment.bottomRight,
            errorBuilder: (_, __, ___) => _cursiveDirector(u, director),
          ),
        ),
      );
    }
    if ((director ?? '').isNotEmpty) return _cursiveDirector(u, director);
    return SizedBox(height: 4 * u);
  }

  Widget _cursiveDirector(double u, String? name) {
    return Padding(
      padding: EdgeInsets.only(right: rightMarginForStamp(u), bottom: 0.25 * u),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 30 * u),
        child: Text(
          name ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.right,
          style: TextStyle(
            color: const Color(0xFF0F172A),
            fontSize: 3.2 * u,
            fontStyle: FontStyle.italic,
            fontWeight: FontWeight.w600,
            height: 1,
          ),
        ),
      ),
    );
  }

  double rightMarginForStamp(double u) =>
      (identity?.stampUrl ?? '').isNotEmpty ? 15 * u : 0;

  /// Photo élève — cadre bordé couleur école, damier de secours (web).
  Widget _studentPhoto(double u, Color primary) {
    const Color kBg = Color(0xFFF2F2F2);
    final String? url = card.student.photoUrl;
    return Container(
      width: 22.5 * u,
      height: 27 * u,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: kBg,
        borderRadius: BorderRadius.circular(1 * u),
        border: Border.all(color: primary, width: 0.5 * u),
      ),
      child: (url ?? '').isNotEmpty
          ? Image.network(
              url!,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  CustomPaint(painter: _CheckerPainter(3.5 * u)),
            )
          : CustomPaint(painter: _CheckerPainter(3.5 * u)),
    );
  }

  /// Ligne de champ « Label : valeur » (labels compacts web : 13 u).
  Widget _fieldRow(
    double u,
    String label,
    String value, {
    bool bold = false,
    bool emergency = false,
  }) {
    return Padding(
      padding: EdgeInsets.only(bottom: 0.2 * u),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 13 * u,
            child: Text(
              label,
              style: TextStyle(
                color: const Color(0xFF1A1A2E),
                fontSize: 2.2 * u,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SizedBox(
            width: 1 * u,
            child: Text(
              ':',
              style: TextStyle(
                color: const Color(0xFF1A1A2E),
                fontSize: 2.2 * u,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: emergency
                    ? const Color(0xFFDC2626)
                    : const Color(0xFF333333),
                fontSize: 2.2 * u,
                fontWeight: emergency || bold ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // VERSO
  // ═══════════════════════════════════════════════════════════════════════════
  Widget _buildVerso(double w, double h, double u) {
    final (Color primary, Color secondary) = _brandColors();
    const String kPickupClause =
        'En cas de maternelle, la personne autorisée venue chercher '
        'l\u2019enfant doit obligatoirement présenter cette carte. Sans '
        'présentation de la carte, la remise de l\u2019enfant ne sera pas '
        'effectuée.';
    final String logoUrl = identity?.logoUrl ?? '';

    return _cardShell(w, h, u, <Widget>[
      // ═══ BACK-HEADER — N° CARTE + CONDITIONS (+ heures maternelle) ═══
      SizedBox(
        height: h * 0.22,
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[primary, secondary],
            ),
          ),
          padding: EdgeInsets.symmetric(horizontal: 4 * u),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'N° CARTE : ${card.cardNumber.isEmpty ? '—' : card.cardNumber}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.92),
                        fontSize: 1.35 * u,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.08 * u,
                        height: 1.1,
                      ),
                    ),
                    SizedBox(height: 0.35 * u),
                    Text(
                      'CONDITIONS D\u2019UTILISATION',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: _isMaternelle ? 1.4 * u : 2 * u,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.15 * u,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
              if (_isMaternelle) SizedBox(width: 2 * u),
              if (_isMaternelle)
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    if (identity?.maternelleSingleExit ?? false)
                      Text(
                        'Sortie unique : ${identity!.maternelleSingleExitTime}',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 1.25 * u,
                          fontWeight: FontWeight.w700,
                          height: 1.35,
                        ),
                      )
                    else ...<Widget>[
                      Text(
                        'Sortie Matin : ${identity?.maternellePickupMorning ?? '12:00'}',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 1.25 * u,
                          height: 1.35,
                        ),
                      ),
                      Text(
                        'Sortie Après-midi : ${identity?.maternellePickupAfternoon ?? '16:30'}',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 1.25 * u,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
            ],
          ),
        ),
      ),

      // ═══ BACK-BODY (conditions + contacts + filigrane logo) ═══
      Expanded(
        child: Stack(
          children: <Widget>[
            if (logoUrl.isNotEmpty)
              Positioned.fill(
                child: Center(
                  child: Opacity(
                    opacity: 0.08,
                    child: SizedBox(
                      width: 35 * u,
                      height: 35 * u,
                      child: Image.network(
                        logoUrl,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(4.5 * u, 1.5 * u, 4.5 * u, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _bulletRow(u, primary, _conditionsText),
                  SizedBox(height: 0.8 * u),
                  if (_isMaternelle) ...<Widget>[
                    _bulletRow(u, primary, kPickupClause),
                    SizedBox(height: 0.8 * u),
                  ],
                  SizedBox(height: 0.6 * u),
                  _contactRow(u, 'Tél', identity?.phonePrimary ?? ''),
                  _contactRow(u, 'Email', identity?.email ?? ''),
                  _contactRow(u, 'Web', identity?.website ?? ''),
                  if ((identity?.cardShowSchoolAddress ?? true) &&
                      _schoolAddress.isNotEmpty)
                    _contactRow(u, 'Adresse', _schoolAddress),
                  if ((identity?.directorName ?? '').isNotEmpty)
                    _contactRow(u, 'Directeur(trice)', identity!.directorName!,
                        bold: true, wide: true),
                ],
              ),
            ),
          ],
        ),
      ),

      // ═══ BACK-FOOTER — dégradé diagonal (clip-path web) + dates + QR ═══
      SizedBox(
        height: 14.5 * u,
        child: ClipPath(
          clipper: const _DiagonalFooterClipper(),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[primary, primary, secondary],
                stops: const <double>[0.0, 0.55, 1.0],
              ),
            ),
            padding: EdgeInsets.symmetric(horizontal: 4 * u),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(top: 1 * u, right: 0.6 * u),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Text(
                          'Émise le : ${_fmtDate(card.generatedAt)}',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.95),
                            fontSize: 1.4 * u,
                            height: 1.4,
                          ),
                        ),
                        if ((card.validUntil ?? '').isNotEmpty)
                          Text(
                            'Expire le : ${_fmtDate(card.validUntil)}',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.95),
                              fontSize: 1.4 * u,
                              height: 1.4,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (identity?.cardShowQRCode ?? true)
                  Container(
                    width: 11.5 * u,
                    height: 11.5 * u,
                    padding: EdgeInsets.all(0.75 * u),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(0.75 * u),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.1),
                          blurRadius: 0.5 * u,
                          offset: Offset(0, 0.25 * u),
                        ),
                      ],
                    ),
                    child: _StylizedQR(
                      u: u,
                      matricule: _nonEmpty(card.student.matricule) ??
                          _nonEmpty(card.student.studentCode) ??
                          card.cardNumber,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ]);
  }

  /// Puce « ■ texte » (term-item web).
  Widget _bulletRow(double u, Color primary, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '■',
          style: TextStyle(
            color: primary,
            fontSize: 1.8 * u,
            fontWeight: FontWeight.w900,
          ),
        ),
        SizedBox(width: 1.5 * u),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: const Color(0xFF444444),
              fontSize: 1.8 * u,
              height: 1.3,
            ),
          ),
        ),
      ],
    );
  }

  /// Ligne de contact « Label : valeur » (labels 11 u, directrice « wide »).
  Widget _contactRow(
    double u,
    String label,
    String value, {
    bool bold = false,
    bool wide = false,
  }) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: 0.12 * u),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              color: const Color(0xFF1A1A2E),
              fontSize: 1.95 * u,
              fontWeight: FontWeight.w700,
            ),
          ),
          Padding(
            padding: EdgeInsets.only(right: 0.4 * u),
            child: Text(
              ' : ',
              style: TextStyle(
                color: const Color(0xFF1A1A2E),
                fontSize: 1.95 * u,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: bold ? const Color(0xFF0F172A) : const Color(0xFF1A1A2E),
                fontSize: 1.95 * u,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Coquille commune de la carte (bordure, ombre, radius 3.5 u) ──────────

  Widget _cardShell(double w, double h, double u, List<Widget> stackChildren) {
    return Container(
      width: w,
      height: h,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(3.5 * u),
        border: Border.all(color: const Color(0xFFF4F4F5), width: 1.5 * u),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 6.25 * u,
            offset: Offset(0, 2.5 * u),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: stackChildren
                .where((Widget child) => child is! Positioned)
                .toList(),
          ),
          ...stackChildren.whereType<Positioned>(),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sous-composants privés
// ─────────────────────────────────────────────────────────────────────────────

/// En-tête officiel par pays (miroir de `document-header.ts` web — Batch 212).
class _CountryDoc {
  const _CountryDoc(this.republic, this.ministry, this.code);
  final String republic;
  final String ministry;
  final String code;
}

/// Réplique exacte des tables `REPUBLIC_LABELS` + `MINISTRIES` du web
/// (palier déduit du niveau : MATERNELLE→PRESCHOOL, SECONDAIRE/SECOND/
/// SUPERIEUR→SECONDARY, sinon PRIMARY ; fallback Bénin).
_CountryDoc _docHeaderFor(String levelCode) {
  const Map<String, String> republicLabels = <String, String>{
    'BJ': 'République du Bénin',
    'CI': 'République de Côte d\u2019Ivoire',
    'TG': 'République togolaise',
    'SN': 'République du Sénégal',
    'ML': 'République du Mali',
    'NE': 'République du Niger',
    'BF': 'République du Burkina Faso',
  };
  const Map<String, Map<String, String>> ministries =
      <String, Map<String, String>>{
    'BJ': <String, String>{
      'PRESCHOOL': 'Ministère des Enseignements Maternel et Primaire',
      'PRIMARY': 'Ministère des Enseignements Maternel et Primaire',
      'SECONDARY':
          'Ministère de l\u2019Enseignement Secondaire, de la Formation Technique et Professionnelle, de la Reconversion et l\u2019Insertion des Jeunes',
    },
    'CI': <String, String>{
      'PRESCHOOL':
          'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de l\u2019Enseignement Technique',
      'PRIMARY':
          'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de l\u2019Enseignement Technique',
      'SECONDARY':
          'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de l\u2019Enseignement Technique',
    },
    'TG': <String, String>{
      'PRESCHOOL':
          'Ministère des Enseignements Primaire, Secondaire, Technique et de l\u2019Artisanat',
      'PRIMARY':
          'Ministère des Enseignements Primaire, Secondaire, Technique et de l\u2019Artisanat',
      'SECONDARY':
          'Ministère des Enseignements Primaire, Secondaire, Technique et de l\u2019Artisanat',
    },
    'NE': <String, String>{
      'PRESCHOOL': 'Ministère de l\u2019Éducation Nationale',
      'PRIMARY': 'Ministère de l\u2019Éducation Nationale',
      'SECONDARY': 'Ministère des Enseignements Secondaire et Supérieur',
    },
    'BF': <String, String>{
      'PRESCHOOL':
          'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de la Promotion des Langues Nationales',
      'PRIMARY':
          'Ministère de l\u2019Éducation Nationale, de l\u2019Alphabétisation et de la Promotion des Langues Nationales',
      'SECONDARY':
          'Ministère de l\u2019Enseignement Secondaire et de la Formation Professionnelle et Technique',
    },
    'ML': <String, String>{
      'PRESCHOOL': 'Ministère de l\u2019Éducation Nationale',
      'PRIMARY': 'Ministère de l\u2019Éducation Nationale',
      'SECONDARY': 'Ministère de l\u2019Éducation Nationale',
    },
    'SN': <String, String>{
      'PRESCHOOL': 'Ministère de l\u2019Éducation Nationale',
      'PRIMARY': 'Ministère de l\u2019Éducation Nationale',
      'SECONDARY': 'Ministère de l\u2019Éducation Nationale',
    },
  };

  final String lvl = levelCode.toUpperCase();
  final bool maternelle = lvl == 'MATERNELLE' || lvl == 'MAT';
  final bool secondaire = lvl == 'SECONDAIRE' ||
      lvl == 'SECONDARY' ||
      lvl == 'SECOND' ||
      lvl == 'SUPERIEUR' ||
      lvl == 'UNIVERSITY' ||
      lvl == 'HIGHER';
  final String tier = maternelle
      ? 'PRESCHOOL'
      : secondaire
          ? 'SECONDARY'
          : 'PRIMARY';

  const String code = 'BJ'; // pays du tenant : fallback web = Bénin
  final Map<String, String> entry =
      ministries[code] ?? ministries['BJ']!;
  return _CountryDoc(
    republicLabels[code] ?? republicLabels['BJ']!,
    entry[tier] ?? entry['PRIMARY']!,
    code,
  );
}

/// Logo école — image distante (contain, fond blanc) sinon pastille blanche
/// avec le sigle en couleur école (règle web `SchoolLogo`).
class _SchoolLogo extends StatelessWidget {
  const _SchoolLogo({
    required this.logoUrl,
    required this.logoText,
    required this.primary,
    required this.size,
  });

  final String logoUrl;
  final String logoText;
  final Color primary;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (logoUrl.isNotEmpty) {
      return Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.06),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(size * 0.12),
        ),
        child: Image.network(
          logoUrl,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => _letters(),
        ),
      );
    }
    return _letters();
  }

  Widget _letters() {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.12),
      ),
      child: Text(
        logoText.substring(0, logoText.length.clamp(0, 3)),
        style: TextStyle(
          color: primary,
          fontSize: size * 0.35,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// Drapeau vectoriel dessiné (aucune lib SVG autorisée) — mêmes compositions
/// que les SVG data-URL du web (BJ, CI, TG, SN, ML, NE, BF).
class _Flag extends StatelessWidget {
  const _Flag({
    required this.code,
    required this.width,
    required this.height,
    required this.u,
  });

  final String code;
  final double width;
  final double height;
  final double u;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(0.2 * u),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.3),
          width: 0.1 * u,
        ),
      ),
      child: _body(),
    );
  }

  Widget _band(Color c, {double? w, double? h}) {
    return Container(width: w, height: h, color: c);
  }

  Widget _star(Color color, double d) {
    return SizedBox(
      width: d,
      height: d,
      child: CustomPaint(painter: _StarPainter(color)),
    );
  }

  Widget _body() {
    switch (code) {
      case 'CI':
        return Row(
          children: <Widget>[
            Expanded(child: _band(const Color(0xFFFFFFFF))),
            Expanded(child: _band(const Color(0xFFF77F00))),
            Expanded(child: _band(const Color(0xFF009E60))),
          ],
        );
      case 'SN':
        return Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(child: _band(const Color(0xFF00853F))),
                Expanded(child: _band(const Color(0xFFFDEF42))),
                Expanded(child: _band(const Color(0xFFE31B23))),
              ],
            ),
            _star(const Color(0xFF00853F), height * 0.36),
          ],
        );
      case 'ML':
        return Row(
          children: <Widget>[
            Expanded(child: _band(const Color(0xFF14B53A))),
            Expanded(child: _band(const Color(0xFFFCD116))),
            Expanded(child: _band(const Color(0xFFCE1126))),
          ],
        );
      case 'NE':
        return Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Column(
              children: <Widget>[
                Expanded(child: _band(const Color(0xFFE05206))),
                Expanded(child: _band(const Color(0xFFFFFFFF))),
                Expanded(child: _band(const Color(0xFF0DB02B))),
              ],
            ),
            Container(
              width: height * 0.28,
              height: height * 0.28,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFE05206),
              ),
            ),
          ],
        );
      case 'BF':
        return Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Column(
              children: <Widget>[
                Expanded(child: _band(const Color(0xFFEF2B2D))),
                Expanded(child: _band(const Color(0xFF009E49))),
              ],
            ),
            _star(const Color(0xFFFCD116), height * 0.36),
          ],
        );
      case 'TG':
        return SizedBox(
          width: width,
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Column(
                children: <Widget>[
                  for (int i = 0; i < 5; i++)
                    Expanded(
                      child: _band(i.isEven
                          ? const Color(0xFF006A4E)
                          : const Color(0xFFFFCE00)),
                    ),
                ],
              ),
              Positioned(
                left: 0,
                top: 0,
                width: width * 0.4,
                height: height * 0.6,
                child: Container(
                  color: const Color(0xFFD21034),
                  alignment: Alignment.center,
                  child: _star(Colors.white, height * 0.3),
                ),
              ),
            ],
          ),
        );
      case 'BJ':
      default:
        return Row(
          children: <Widget>[
            _band(const Color(0xFF008751), w: width * 0.4),
            Expanded(
              child: Column(
                children: <Widget>[
                  Expanded(child: _band(const Color(0xFFFCD116))),
                  Expanded(child: _band(const Color(0xFFE8112D))),
                ],
              ),
            ),
          ],
        );
    }
  }
}

/// Étoile à 5 branches vectorielle.
class _StarPainter extends CustomPainter {
  _StarPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double cx = size.width / 2;
    final double cy = size.height / 2;
    final double rOut = size.width / 2;
    final double rIn = rOut * 0.42;
    final Path path = Path();
    for (int i = 0; i < 10; i++) {
      final double angle = -math.pi / 2 + i * math.pi / 5;
      final double r = i.isEven ? rOut : rIn;
      final double x = cx + r * math.cos(angle);
      final double y = cy + r * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_StarPainter oldDelegate) => oldDelegate.color != color;
}

/// Damier 45° — réplique du placeholder photo web (4 linear-gradients CSS
/// #d9d9d9 sur fond #f2f2f2, tuile 3.5 cqw).
class _CheckerPainter extends CustomPainter {
  _CheckerPainter(this.tile);
  final double tile;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFF2F2F2));
    final Paint grey = Paint()..color = const Color(0xFFD9D9D9);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(math.pi / 4);
    final double extent =
        math.sqrt(size.width * size.width + size.height * size.height);
    final int count = (extent / tile).ceil() + 2;
    final double start = -extent / 2;
    for (int ix = 0; ix < count; ix++) {
      for (int iy = 0; iy < count; iy++) {
        if ((ix + iy).isOdd) continue;
        canvas.drawRect(
          Rect.fromLTWH(start + ix * tile, start + iy * tile, tile, tile),
          grey,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CheckerPainter oldDelegate) => oldDelegate.tile != tile;
}

/// QR stylisé SANS lib (qr_flutter interdit) : damier 7×7 avec la MÊME
/// formule que le fallback web `RealQRCode` (`(i*11+5)%7 < 4`), coins type
/// finder, et matricule en pastille PAR-DESSUS.
class _StylizedQR extends StatelessWidget {
  const _StylizedQR({required this.u, required this.matricule});

  final double u;
  final String matricule;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        const CustomPaint(painter: _QRPainter()),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.all(0.8 * u),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 1.2 * u, vertical: 0.4 * u),
              constraints: BoxConstraints(maxWidth: 9 * u),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(0.8 * u),
                border: Border.all(color: Colors.black, width: 0.18 * u),
              ),
              child: Text(
                matricule.isEmpty ? '—' : matricule,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.black,
                  fontSize: 1.9 * u,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _QRPainter extends CustomPainter {
  const _QRPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const int n = 7;
    final double cell = size.width / n;
    final Paint black = Paint()..color = const Color(0xFF000000);
    final Paint white = Paint()..color = const Color(0xFFFFFFFF);
    canvas.drawRect(Offset.zero & size, white);
    // Même formule pseudo-aléatoire que le fallback web RealQRCode.
    for (int i = 0; i < n * n; i++) {
      if ((i * 11 + 5) % 7 < 4) {
        final int x = i % n;
        final int y = i ~/ n;
        canvas.drawRect(
          Rect.fromLTWH(x * cell, y * cell, cell, cell),
          black,
        );
      }
    }
    _finder(canvas, black, white, cell, 0, 0);
    _finder(canvas, black, white, cell, 4, 0);
    _finder(canvas, black, white, cell, 0, 4);
  }

  void _finder(
    Canvas canvas,
    Paint black,
    Paint white,
    double cell,
    int cx,
    int cy,
  ) {
    canvas.drawRect(
      Rect.fromLTWH(cx * cell, cy * cell, 3 * cell, 3 * cell),
      black,
    );
    canvas.drawRect(
      Rect.fromLTWH((cx + 0.7) * cell, (cy + 0.7) * cell, 1.6 * cell, 1.6 * cell),
      white,
    );
    canvas.drawRect(
      Rect.fromLTWH((cx + 1.1) * cell, (cy + 1.1) * cell, 0.8 * cell, 0.8 * cell),
      black,
    );
  }

  @override
  bool shouldRepaint(_QRPainter oldDelegate) => false;
}

/// Clip-path du footer verso : `polygon(0 30%, 100% 0, 100% 100%, 0 100%)`.
class _DiagonalFooterClipper extends CustomClipper<Path> {
  const _DiagonalFooterClipper();

  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(0, size.height * 0.30)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(_DiagonalFooterClipper oldDelegate) => false;
}

// ─────────────────────────────────────────────────────────────────────────────
// Helpers locaux (parse tolérant — symboles privés des autres fichiers
// inaccessibles, recopiés localement)
// ─────────────────────────────────────────────────────────────────────────────

String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');

String? _nonEmpty(String? v) => (v == null || v.isEmpty) ? null : v;

/// Date FR dd/MM/yyyy (équivalent `toLocaleDateString('fr-FR')` web).
String _fmtDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return '—';
  final String mm = d.month.toString().padLeft(2, '0');
  final String dd = d.day.toString().padLeft(2, '0');
  return '$dd/$mm/${d.year}';
}

/// Hex web (#RGB/#RRGGBB) → Color, null si invalide (normalizeHex web).
Color? _tryHex(String? hex) {
  if (hex == null) return null;
  String h = hex.trim().replaceFirst('#', '');
  if (h.length == 3) {
    h = h.split('').map((String c) => c + c).join();
  }
  if (h.length != 6) return null;
  final int? v = int.tryParse(h, radix: 16);
  return v == null ? null : Color(0xFF000000 | v);
}

double _luminance(Color c) =>
    (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) / 255;

/// Assombrit jusqu'à luminance ≤ [maxLum] (garde la teinte) — algo web
/// `darkenUntil` (24 itérations max, facteur 0,92).
Color _darkenUntil(Color c, double maxLum) {
  double r = c.r * 255;
  double g = c.g * 255;
  double b = c.b * 255;
  int guard = 0;
  while (_luminance(Color.fromARGB(
              255, r.round().clamp(0, 255), g.round().clamp(0, 255), b.round().clamp(0, 255))) >
          maxLum &&
      guard < 24) {
    r *= 0.92;
    g *= 0.92;
    b *= 0.92;
    guard++;
  }
  return Color.fromARGB(255, r.round().clamp(0, 255), g.round().clamp(0, 255),
      b.round().clamp(0, 255));
}

/// Éclaircit un hex d'un montant fixe (0-255) — algo web `lighten`.
Color _lighten(Color c, double amount) {
  int clamp255(double v) => v.round().clamp(0, 255);
  return Color.fromARGB(
    255,
    clamp255(c.r * 255 + amount),
    clamp255(c.g * 255 + amount),
    clamp255(c.b * 255 + amount),
  );
}
