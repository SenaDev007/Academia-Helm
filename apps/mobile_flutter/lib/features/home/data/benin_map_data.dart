// ⭐ GÉNÉRÉ AUTOMATIQUEMENT — NE PAS ÉDITER À LA MAIN
// scripts/gen_benin_dart.py ← apps/web-app/src/data/benin-departments.ts,
// benin-cities.ts, components/portal/BeninMap.tsx (mêmes chiffres, mêmes
// tracés SVG, mêmes positions de labels que la carte web « Accéder à votre
// portail »). Régénérer : python3 scripts/gen_benin_dart.py

/// Ignorer ce fichier pour le linter (données générées).
// ignore_for_file: lines_longer_than_80_chars

/// Circonscription scolaire (primaire) d'un département — nom + compteurs.
class Circumscription {
  final String name;
  final int schoolCount;
  final int studentCount;
  final int teacherCount;
  final double femalePercent;
  const Circumscription({
    required this.name,
    required this.schoolCount,
    required this.studentCount,
    required this.teacherCount,
    required this.femalePercent,
  });
}

/// Bloc « Secondaire » d'un département.
class SecondaireData {
  final int schoolCount;
  final int studentCount;
  final int teacherCount;
  final double femalePercent;
  final int publicCount;
  final int privateCount;
  const SecondaireData({
    required this.schoolCount,
    required this.studentCount,
    required this.teacherCount,
    required this.femalePercent,
    required this.publicCount,
    required this.privateCount,
  });
}

/// Département du Bénin — données gouvernementales (MEMP / MESTFP).
class DepartmentData {
  final String code;
  final String name;
  final String capital;
  final int area; // km²
  final int population;
  // Primaire (Maternelle + Primaire)
  final int schoolCount;
  final int teacherCount;
  final int studentCount;
  final double femalePercent;
  final int publicCount;
  final int privateCount;
  final List<String> communes;
  // Secondaire
  final SecondaireData secondaire;
  // Circonscriptions scolaires (primaire)
  final List<Circumscription> circumscriptions;
  const DepartmentData({
    required this.code,
    required this.name,
    required this.capital,
    required this.area,
    required this.population,
    required this.schoolCount,
    required this.teacherCount,
    required this.studentCount,
    required this.femalePercent,
    required this.publicCount,
    required this.privateCount,
    required this.communes,
    required this.secondaire,
    required this.circumscriptions,
  });
}

/// Les 12 départements — ordre et valeurs identiques au web.
const List<DepartmentData> kBeninDepartments = <DepartmentData>[
  DepartmentData(
    code: 'AL', name: 'Alibori', capital: 'Kandi',
    area: 26242, population: 868044,
    schoolCount: 855, teacherCount: 2853, studentCount: 155225, femalePercent: 48,
    publicCount: 659, privateCount: 196,
    communes: <String>['Banikoara', 'Kandi', 'Malanville', 'Gogounou', 'Ségbana', 'Karimama'],
    secondaire: SecondaireData(schoolCount: 103, studentCount: 43915, teacherCount: 1833, femalePercent: 46.6, publicCount: 51, privateCount: 52),
    circumscriptions: <Circumscription>[Circumscription(name: 'Banikoara', schoolCount: 279, studentCount: 41792, teacherCount: 889, femalePercent: 46.5), Circumscription(name: 'Kandi', schoolCount: 191, studentCount: 32843, teacherCount: 704, femalePercent: 48.2), Circumscription(name: 'Malanville', schoolCount: 128, studentCount: 27397, teacherCount: 415, femalePercent: 46), Circumscription(name: 'Gogounou', schoolCount: 119, studentCount: 26245, teacherCount: 428, femalePercent: 50.9), Circumscription(name: 'Ségbana', schoolCount: 77, studentCount: 18191, teacherCount: 249, femalePercent: 49), Circumscription(name: 'Karimama', schoolCount: 61, studentCount: 8757, teacherCount: 168, femalePercent: 49.6)],
  ),
  DepartmentData(
    code: 'AT', name: 'Atacora', capital: 'Natitingou',
    area: 20499, population: 779206,
    schoolCount: 1159, teacherCount: 3928, studentCount: 151819, femalePercent: 49.4,
    publicCount: 909, privateCount: 250,
    communes: <String>['Natitingou', 'Matéri', 'Boukoumbé', 'Kouandé', 'Tanguiéta', 'Cobly', 'Kérou', 'Péhunco', 'Toucountouna'],
    secondaire: SecondaireData(schoolCount: 146, studentCount: 50269, teacherCount: 2577, femalePercent: 45.6, publicCount: 83, privateCount: 63),
    circumscriptions: <Circumscription>[Circumscription(name: 'Natitingou', schoolCount: 219, studentCount: 21755, teacherCount: 861, femalePercent: 50.6), Circumscription(name: 'Matéri', schoolCount: 159, studentCount: 20446, teacherCount: 511, femalePercent: 50.2), Circumscription(name: 'Boukoumbé', schoolCount: 142, studentCount: 15222, teacherCount: 471, femalePercent: 48.6), Circumscription(name: 'Kouandé', schoolCount: 138, studentCount: 13070, teacherCount: 463, femalePercent: 50), Circumscription(name: 'Tanguiéta', schoolCount: 115, studentCount: 17687, teacherCount: 371, femalePercent: 48.7), Circumscription(name: 'Cobly', schoolCount: 108, studentCount: 20785, teacherCount: 368, femalePercent: 48.4), Circumscription(name: 'Kérou', schoolCount: 104, studentCount: 17004, teacherCount: 348, femalePercent: 48), Circumscription(name: 'Péhunco', schoolCount: 102, studentCount: 16690, teacherCount: 320, femalePercent: 50.2), Circumscription(name: 'Toucountouna', schoolCount: 72, studentCount: 9160, teacherCount: 215, femalePercent: 49.7)],
  ),
  DepartmentData(
    code: 'AQ', name: 'Atlantique', capital: 'Allada',
    area: 3233, population: 1398224,
    schoolCount: 3514, teacherCount: 12540, studentCount: 408418, femalePercent: 48.2,
    publicCount: 1028, privateCount: 2486,
    communes: <String>['Abomey-Calavi', 'Ouidah', 'Allada', 'Zè', 'Tori-Bossito', 'Toffo', 'Kpomassè', 'So-Ava'],
    secondaire: SecondaireData(schoolCount: 1161, studentCount: 250062, teacherCount: 14965, femalePercent: 49.2, publicCount: 108, privateCount: 1053),
    circumscriptions: <Circumscription>[Circumscription(name: 'Abomey-Calavi 2', schoolCount: 647, studentCount: 61924, teacherCount: 2117, femalePercent: 49.3), Circumscription(name: 'Abomey-Calavi 4', schoolCount: 580, studentCount: 62775, teacherCount: 2043, femalePercent: 48.7), Circumscription(name: 'Ouidah', schoolCount: 527, studentCount: 57641, teacherCount: 1768, femalePercent: 48.3), Circumscription(name: 'Abomey-Calavi 1', schoolCount: 471, studentCount: 50373, teacherCount: 1800, femalePercent: 49.6), Circumscription(name: 'Allada', schoolCount: 298, studentCount: 37948, teacherCount: 1054, femalePercent: 47.7), Circumscription(name: 'Zè', schoolCount: 243, studentCount: 30134, teacherCount: 852, femalePercent: 47.9), Circumscription(name: 'Abomey-Calavi 3', schoolCount: 228, studentCount: 26262, teacherCount: 787, femalePercent: 48.5), Circumscription(name: 'Tori-Bossito', schoolCount: 189, studentCount: 24591, teacherCount: 658, femalePercent: 47.8), Circumscription(name: 'Toffo', schoolCount: 156, studentCount: 27051, teacherCount: 669, femalePercent: 46.4), Circumscription(name: 'Kpomassè', schoolCount: 104, studentCount: 14077, teacherCount: 455, femalePercent: 47.5), Circumscription(name: 'So-Ava', schoolCount: 71, studentCount: 15642, teacherCount: 337, femalePercent: 42.2)],
  ),
  DepartmentData(
    code: 'BO', name: 'Borgou', capital: 'Parakou',
    area: 25856, population: 1214530,
    schoolCount: 1704, teacherCount: 6300, studentCount: 290164, femalePercent: 50.3,
    publicCount: 1112, privateCount: 592,
    communes: <String>['Parakou', 'Nikki', 'Tchaourou', 'Bembèrèkè', 'N\'Dali', 'Kalalé', 'Sinendé', 'Pèrérè'],
    secondaire: SecondaireData(schoolCount: 299, studentCount: 109201, teacherCount: 4906, femalePercent: 50, publicCount: 101, privateCount: 198),
    circumscriptions: <Circumscription>[Circumscription(name: 'Parakou 1', schoolCount: 289, studentCount: 44276, teacherCount: 1219, femalePercent: 49), Circumscription(name: 'Parakou 2', schoolCount: 252, studentCount: 39291, teacherCount: 1119, femalePercent: 49.5), Circumscription(name: 'Nikki', schoolCount: 205, studentCount: 33624, teacherCount: 643, femalePercent: 51.9), Circumscription(name: 'Tchaourou 1', schoolCount: 182, studentCount: 37075, teacherCount: 717, femalePercent: 48), Circumscription(name: 'Bembèrèkè', schoolCount: 168, studentCount: 30277, teacherCount: 549, femalePercent: 51.3), Circumscription(name: 'N\'Dali', schoolCount: 149, studentCount: 28894, teacherCount: 641, femalePercent: 51.1), Circumscription(name: 'Kalalé', schoolCount: 135, studentCount: 22127, teacherCount: 347, femalePercent: 52.1), Circumscription(name: 'Sinendé', schoolCount: 117, studentCount: 22923, teacherCount: 366, femalePercent: 52), Circumscription(name: 'Pèrérè', schoolCount: 111, studentCount: 13539, teacherCount: 329, femalePercent: 52), Circumscription(name: 'Tchaourou 2', schoolCount: 96, studentCount: 18138, teacherCount: 370, femalePercent: 48.9)],
  ),
  DepartmentData(
    code: 'CO', name: 'Collines', capital: 'Savalou',
    area: 13931, population: 716558,
    schoolCount: 1105, teacherCount: 4242, studentCount: 156462, femalePercent: 47.8,
    publicCount: 908, privateCount: 197,
    communes: <String>['Dassa-Zoumè', 'Glazoué', 'Savalou', 'Savè', 'Bantè', 'Ouèssè'],
    secondaire: SecondaireData(schoolCount: 161, studentCount: 64990, teacherCount: 2861, femalePercent: 44.8, publicCount: 104, privateCount: 57),
    circumscriptions: <Circumscription>[Circumscription(name: 'Dassa-Zoumè', schoolCount: 218, studentCount: 23555, teacherCount: 766, femalePercent: 48.5), Circumscription(name: 'Glazoué', schoolCount: 208, studentCount: 30789, teacherCount: 806, femalePercent: 48.5), Circumscription(name: 'Savalou', schoolCount: 203, studentCount: 31733, teacherCount: 800, femalePercent: 47.6), Circumscription(name: 'Savè', schoolCount: 164, studentCount: 19772, teacherCount: 600, femalePercent: 47.2), Circumscription(name: 'Bantè', schoolCount: 163, studentCount: 26703, teacherCount: 635, femalePercent: 48.2), Circumscription(name: 'Ouèssè', schoolCount: 149, studentCount: 23910, teacherCount: 635, femalePercent: 46.3)],
  ),
  DepartmentData(
    code: 'KO', name: 'Couffo', capital: 'Dogbo',
    area: 2404, population: 554418,
    schoolCount: 867, teacherCount: 3819, studentCount: 129465, femalePercent: 47,
    publicCount: 742, privateCount: 125,
    communes: <String>['Aplahoué', 'Klouékanmè', 'Dogbo', 'Djakotomey', 'Lalo', 'Toviklin'],
    secondaire: SecondaireData(schoolCount: 114, studentCount: 44832, teacherCount: 2170, femalePercent: 43.8, publicCount: 83, privateCount: 31),
    circumscriptions: <Circumscription>[Circumscription(name: 'Aplahoué', schoolCount: 204, studentCount: 25102, teacherCount: 803, femalePercent: 46.1), Circumscription(name: 'Klouékanmè', schoolCount: 154, studentCount: 24332, teacherCount: 689, femalePercent: 47.5), Circumscription(name: 'Dogbo', schoolCount: 143, studentCount: 16090, teacherCount: 664, femalePercent: 47.8), Circumscription(name: 'Djakotomey', schoolCount: 141, studentCount: 25109, teacherCount: 667, femalePercent: 47.3), Circumscription(name: 'Lalo', schoolCount: 118, studentCount: 23667, teacherCount: 534, femalePercent: 45.2), Circumscription(name: 'Toviklin', schoolCount: 107, studentCount: 15165, teacherCount: 462, femalePercent: 49.3)],
  ),
  DepartmentData(
    code: 'DO', name: 'Donga', capital: 'Djougou',
    area: 11066, population: 544149,
    schoolCount: 899, teacherCount: 3287, studentCount: 143783, femalePercent: 48.1,
    publicCount: 722, privateCount: 177,
    communes: <String>['Djougou', 'Ouaké', 'Bassila', 'Copargo'],
    secondaire: SecondaireData(schoolCount: 124, studentCount: 41008, teacherCount: 1942, femalePercent: 45.6, publicCount: 68, privateCount: 56),
    circumscriptions: <Circumscription>[Circumscription(name: 'Djougou I', schoolCount: 244, studentCount: 39498, teacherCount: 975, femalePercent: 47.7), Circumscription(name: 'Djougou II', schoolCount: 228, studentCount: 38203, teacherCount: 803, femalePercent: 47.8), Circumscription(name: 'Ouaké', schoolCount: 128, studentCount: 18506, teacherCount: 450, femalePercent: 49.2), Circumscription(name: 'Bassila 1', schoolCount: 120, studentCount: 21522, teacherCount: 483, femalePercent: 48.7), Circumscription(name: 'Copargo', schoolCount: 104, studentCount: 12882, teacherCount: 313, femalePercent: 48.1), Circumscription(name: 'Bassila 2', schoolCount: 75, studentCount: 13172, teacherCount: 263, femalePercent: 47.4)],
  ),
  DepartmentData(
    code: 'LI', name: 'Littoral', capital: 'Cotonou',
    area: 79, population: 1150360,
    schoolCount: 1105, teacherCount: 3729, studentCount: 104637, femalePercent: 49.6,
    publicCount: 269, privateCount: 835,
    communes: <String>['Cotonou'],
    secondaire: SecondaireData(schoolCount: 371, studentCount: 93167, teacherCount: 5914, femalePercent: 49.9, publicCount: 24, privateCount: 347),
    circumscriptions: <Circumscription>[Circumscription(name: 'Cotonou 2', schoolCount: 422, studentCount: 37747, teacherCount: 1380, femalePercent: 49.7), Circumscription(name: 'Cotonou 1', schoolCount: 330, studentCount: 29599, teacherCount: 1152, femalePercent: 50.2), Circumscription(name: 'Cotonou 3', schoolCount: 246, studentCount: 22887, teacherCount: 765, femalePercent: 49.2), Circumscription(name: 'Cotonou 4', schoolCount: 107, studentCount: 14404, teacherCount: 432, femalePercent: 48.8)],
  ),
  DepartmentData(
    code: 'MO', name: 'Mono', capital: 'Lokossa',
    area: 1605, population: 497243,
    schoolCount: 836, teacherCount: 3670, studentCount: 101807, femalePercent: 48.3,
    publicCount: 636, privateCount: 200,
    communes: <String>['Houéyogbé', 'Lokossa', 'Comè', 'Bopa', 'Grand-Popo', 'Athiémé'],
    secondaire: SecondaireData(schoolCount: 148, studentCount: 56867, teacherCount: 3091, femalePercent: 47.2, publicCount: 74, privateCount: 74),
    circumscriptions: <Circumscription>[Circumscription(name: 'Houéyogbé', schoolCount: 183, studentCount: 18886, teacherCount: 771, femalePercent: 48.2), Circumscription(name: 'Lokossa', schoolCount: 166, studentCount: 27357, teacherCount: 841, femalePercent: 48.9), Circumscription(name: 'Comè', schoolCount: 165, studentCount: 19369, teacherCount: 746, femalePercent: 48.8), Circumscription(name: 'Bopa', schoolCount: 129, studentCount: 14317, teacherCount: 534, femalePercent: 46.9), Circumscription(name: 'Grand-Popo', schoolCount: 102, studentCount: 9117, teacherCount: 388, femalePercent: 48.5), Circumscription(name: 'Athiémé', schoolCount: 91, studentCount: 12761, teacherCount: 390, femalePercent: 48.2)],
  ),
  DepartmentData(
    code: 'OU', name: 'Ouémé', capital: 'Porto-Novo',
    area: 2807, population: 1096740,
    schoolCount: 2660, teacherCount: 9560, studentCount: 303832, femalePercent: 48.4,
    publicCount: 938, privateCount: 1722,
    communes: <String>['Porto-Novo', 'Sèmè-Podji', 'Akpro-Missérété', 'Adjarra', 'Avrankou', 'Dangbo', 'Adjohoun', 'Bonou', 'Aguégués'],
    secondaire: SecondaireData(schoolCount: 575, studentCount: 191593, teacherCount: 10642, femalePercent: 50.3, publicCount: 89, privateCount: 486),
    circumscriptions: <Circumscription>[Circumscription(name: 'Porto-Novo 1', schoolCount: 470, studentCount: 40555, teacherCount: 1523, femalePercent: 49.1), Circumscription(name: 'Sèmè-Podji 2', schoolCount: 342, studentCount: 36365, teacherCount: 1302, femalePercent: 49), Circumscription(name: 'Akpro-Missérété', schoolCount: 339, studentCount: 46776, teacherCount: 1308, femalePercent: 47.6), Circumscription(name: 'Sèmè-Podji 1', schoolCount: 325, studentCount: 31972, teacherCount: 1081, femalePercent: 48.6), Circumscription(name: 'Adjarra', schoolCount: 303, studentCount: 30657, teacherCount: 1052, femalePercent: 48.5), Circumscription(name: 'Avrankou', schoolCount: 290, studentCount: 42614, teacherCount: 1203, femalePercent: 48.4), Circumscription(name: 'Porto-Novo 2', schoolCount: 184, studentCount: 15972, teacherCount: 553, femalePercent: 48.7), Circumscription(name: 'Dangbo', schoolCount: 171, studentCount: 23754, teacherCount: 656, femalePercent: 46.9), Circumscription(name: 'Adjohoun', schoolCount: 124, studentCount: 19161, teacherCount: 463, femalePercent: 48.5), Circumscription(name: 'Bonou', schoolCount: 75, studentCount: 10955, teacherCount: 280, femalePercent: 48.7), Circumscription(name: 'Aguégués', schoolCount: 37, studentCount: 5051, teacherCount: 139, femalePercent: 49.2)],
  ),
  DepartmentData(
    code: 'PL', name: 'Plateau', capital: 'Pobè',
    area: 3264, population: 622372,
    schoolCount: 928, teacherCount: 3505, studentCount: 139774, femalePercent: 47,
    publicCount: 624, privateCount: 304,
    communes: <String>['Kétou', 'Ifangni', 'Adja-Ouèrè', 'Pobè', 'Sakété'],
    secondaire: SecondaireData(schoolCount: 132, studentCount: 57815, teacherCount: 2684, femalePercent: 47.1, publicCount: 65, privateCount: 67),
    circumscriptions: <Circumscription>[Circumscription(name: 'Kétou', schoolCount: 226, studentCount: 38155, teacherCount: 849, femalePercent: 46), Circumscription(name: 'Ifangni', schoolCount: 195, studentCount: 25999, teacherCount: 772, femalePercent: 48.3), Circumscription(name: 'Adja-Ouèrè', schoolCount: 177, studentCount: 28133, teacherCount: 664, femalePercent: 46.6), Circumscription(name: 'Pobè', schoolCount: 169, studentCount: 27006, teacherCount: 627, femalePercent: 46.5), Circumscription(name: 'Sakété', schoolCount: 161, studentCount: 20481, teacherCount: 593, femalePercent: 48.2)],
  ),
  DepartmentData(
    code: 'ZO', name: 'Zou', capital: 'Abomey',
    area: 5106, population: 852772,
    schoolCount: 1509, teacherCount: 5872, studentCount: 208339, femalePercent: 47.8,
    publicCount: 1097, privateCount: 412,
    communes: <String>['Bohicon', 'Za-Kpota', 'Djidja', 'Abomey', 'Zogbodomey', 'Agbangnizou', 'Zagnanado', 'Ouinhi', 'Covè'],
    secondaire: SecondaireData(schoolCount: 218, studentCount: 85349, teacherCount: 4028, femalePercent: 45.1, publicCount: 93, privateCount: 125),
    circumscriptions: <Circumscription>[Circumscription(name: 'Bohicon 2', schoolCount: 231, studentCount: 31494, teacherCount: 909, femalePercent: 48.7), Circumscription(name: 'Za-Kpota', schoolCount: 199, studentCount: 32771, teacherCount: 805, femalePercent: 46.7), Circumscription(name: 'Djidja', schoolCount: 192, studentCount: 22543, teacherCount: 701, femalePercent: 46.2), Circumscription(name: 'Abomey', schoolCount: 187, studentCount: 24977, teacherCount: 703, femalePercent: 48.8), Circumscription(name: 'Zogbodomey', schoolCount: 164, studentCount: 25900, teacherCount: 642, femalePercent: 47.2), Circumscription(name: 'Bohicon 1', schoolCount: 140, studentCount: 23705, teacherCount: 632, femalePercent: 49.3), Circumscription(name: 'Agbangnizou', schoolCount: 133, studentCount: 17555, teacherCount: 534, femalePercent: 47.9), Circumscription(name: 'Zagnanado', schoolCount: 100, studentCount: 8748, teacherCount: 329, femalePercent: 47), Circumscription(name: 'Ouinhi', schoolCount: 89, studentCount: 9465, teacherCount: 316, femalePercent: 45.9), Circumscription(name: 'Covè', schoolCount: 74, studentCount: 11181, teacherCount: 301, femalePercent: 49.2)],
  ),
];

/// Totaux nationaux — recalculés à partir de [kBeninDepartments] (identique
/// aux `reduce` TS de BENIN_TOTALS / BENIN_SECONDAIRE_TOTALS).

/// Totaux primaire (somme des départements, comme le web).
final Map<String, int> beninTotals = () {
  int schools = 0, teachers = 0, students = 0, pub = 0, priv = 0;
  for (final DepartmentData d in kBeninDepartments) {
    schools += d.schoolCount;
    teachers += d.teacherCount;
    students += d.studentCount;
    pub += d.publicCount;
    priv += d.privateCount;
  }
  return <String, int>{
    'schools': schools,
    'teachers': teachers,
    'students': students,
    'departments': kBeninDepartments.length,
    'publicCount': pub,
    'privateCount': priv,
  };
}();

/// Totaux secondaire (somme des blocs secondaire, comme le web).
final Map<String, int> beninSecondaireTotals = () {
  int schools = 0, teachers = 0, students = 0, pub = 0, priv = 0;
  for (final DepartmentData d in kBeninDepartments) {
    schools += d.secondaire.schoolCount;
    teachers += d.secondaire.teacherCount;
    students += d.secondaire.studentCount;
    pub += d.secondaire.publicCount;
    priv += d.secondaire.privateCount;
  }
  return <String, int>{
    'schools': schools,
    'teachers': teachers,
    'students': students,
    'publicCount': pub,
    'privateCount': priv,
  };
}();

/// Tracés SVG des 12 départements — IDENTIQUES à DEPT_PATHS (web),
/// commandes M + L implicite + Z en coordonnées absolues (viewBox 360×400).
const Map<String, String> kDeptPaths = <String, String>{
  'AL': 'M274.9,114.5 274.7,111.6 273.2,111.7 273.2,111.1 271.6,110.9 271.3,108.3 270.2,107.5 269.3,107.1 269.2,106.4 269.2,105.3 269.5,103.8 270.8,100.7 269.0,94.5 268.0,93.5 267.7,89.6 268.0,88.5 268.0,87.8 267.3,87.4 265.2,87.0 260.8,83.6 253.7,76.9 254.9,71.1 255.8,65.8 256.6,64.0 256.7,62.4 257.3,60.1 258.8,55.7 259.7,53.7 259.9,52.4 259.1,51.8 257.7,50.9 257.0,49.9 255.2,48.8 255.0,47.6 254.6,46.8 253.4,45.5 251.9,44.5 250.0,44.2 249.5,43.4 248.0,42.3 245.8,41.0 244.8,41.5 243.4,42.1 242.1,41.7 241.8,41.0 239.4,37.8 238.8,36.1 238.6,34.3 238.3,33.6 237.0,32.4 233.9,30.3 233.6,28.3 232.1,26.6 230.1,26.7 229.9,25.6 228.5,24.2 224.4,22.5 224.6,21.6 224.2,19.3 223.2,18.1 222.1,17.4 219.9,16.6 218.6,15.5 216.6,13.5 215.3,11.4 213.3,9.5 211.1,8.0 210.2,8.0 208.9,8.5 208.1,8.9 207.2,9.1 205.3,10.9 204.1,10.6 203.6,10.8 203.3,12.9 203.1,13.8 202.4,15.0 201.4,14.5 200.6,13.9 199.6,14.1 198.9,14.8 198.2,15.0 197.8,14.6 196.9,14.3 196.2,14.8 196.1,15.2 195.3,15.3 194.6,16.3 192.8,15.0 191.7,14.9 191.7,15.7 191.6,16.7 191.1,17.3 190.2,16.2 189.7,16.0 189.4,16.5 189.4,17.2 189.2,17.9 188.6,17.7 188.2,16.8 187.8,16.5 187.2,16.6 187.0,17.0 186.4,17.1 185.4,16.8 184.5,17.1 185.3,20.7 185.6,21.7 185.9,25.5 186.0,26.3 186.5,27.2 186.7,28.1 186.8,28.9 187.9,30.0 188.0,32.2 191.2,33.3 191.3,35.0 190.0,35.9 189.0,35.3 188.6,36.3 188.0,36.9 186.3,36.5 185.9,37.9 186.8,39.0 187.0,40.2 186.8,41.2 187.1,42.3 186.7,43.0 186.0,43.5 185.7,44.3 185.7,46.1 185.1,47.8 182.8,49.7 181.4,51.7 181.6,53.2 182.0,55.0 180.7,55.9 179.9,56.2 178.8,56.3 178.5,56.5 177.0,57.1 176.1,58.0 175.2,58.3 174.3,58.4 166.9,65.5 163.1,68.5 163.8,69.2 178.2,96.2 180.7,96.5 183.3,97.8 185.4,100.5 183.1,101.5 180.4,104.3 179.5,105.5 179.0,108.7 178.7,111.8 179.1,125.5 182.6,126.7 185.4,126.5 188.5,126.4 190.5,125.1 191.5,124.8 195.0,125.3 196.1,126.7 197.0,128.0 199.2,128.9 202.6,129.5 205.4,129.3 206.4,128.6 207.3,127.5 209.5,125.3 213.1,125.4 216.8,125.2 217.5,127.3 218.8,128.1 221.1,128.6 230.2,127.3 235.2,125.3 244.9,122.5 246.1,121.5 247.4,121.9 248.6,121.8 250.4,120.8 257.8,119.0 267.3,116.3 266.9,117.4 268.8,117.0 271.4,115.8 272.9,114.9 274.9,114.5 Z',
  'AT': 'M179.1,125.5 178.7,111.8 179.0,108.7 179.5,105.5 180.4,104.3 183.1,101.5 185.4,100.5 183.3,97.8 180.7,96.5 178.2,96.2 163.8,69.2 163.1,68.5 156.0,68.0 155.0,67.1 153.3,67.2 151.7,67.8 149.7,67.6 149.1,68.0 147.9,68.2 147.0,68.6 145.6,68.8 144.5,68.3 143.0,68.9 141.4,69.8 138.5,70.6 136.1,70.4 135.8,69.7 135.1,68.4 134.2,67.7 132.7,66.9 131.2,67.1 130.5,66.6 129.7,67.0 128.6,66.9 127.0,66.1 126.3,66.2 123.5,67.9 122.8,68.9 123.1,70.0 122.9,71.1 122.4,71.8 120.8,71.9 119.8,72.5 119.0,73.3 118.3,74.0 119.4,75.0 120.4,76.1 119.6,77.0 118.0,77.5 116.3,76.6 115.9,76.1 114.5,76.0 114.0,76.5 114.5,77.3 115.1,77.8 115.6,78.5 115.5,79.4 114.6,80.2 113.9,80.0 112.7,79.2 111.5,79.5 109.0,79.7 109.0,79.6 108.0,78.7 107.4,79.1 106.6,79.6 106.8,81.0 107.6,81.9 108.1,83.1 108.6,84.5 108.6,85.5 107.7,85.9 106.5,85.1 105.8,85.4 104.7,86.4 102.1,87.6 102.3,88.3 102.9,88.0 103.6,88.2 103.6,89.1 104.6,90.1 105.4,92.3 106.1,92.7 106.6,93.3 106.4,93.8 105.9,94.0 104.4,92.9 103.1,92.5 101.9,92.8 100.7,92.8 99.4,91.6 98.2,91.1 96.4,91.3 96.5,92.4 95.8,93.2 95.1,94.3 95.2,95.4 95.9,96.1 93.1,96.8 91.5,101.6 92.4,103.9 91.1,104.9 90.7,108.8 86.4,113.4 86.0,114.3 86.5,121.1 86.0,123.1 84.9,125.9 84.8,133.7 121.1,157.3 121.4,157.7 121.7,158.1 135.6,157.3 138.2,156.7 140.6,155.4 142.3,154.4 144.1,151.6 148.5,150.9 149.5,151.9 151.6,153.4 153.6,153.1 156.7,153.2 158.4,153.3 160.4,153.0 161.9,153.1 163.3,152.9 165.1,153.4 166.6,153.4 168.4,153.4 168.5,153.2 170.3,153.3 173.6,153.3 176.8,152.2 178.5,151.2 179.9,148.9 179.8,147.7 179.4,145.7 178.4,142.8 177.6,140.8 175.9,137.4 174.5,136.6 173.8,134.6 173.5,133.3 174.4,130.6 175.9,128.3 178.5,126.9 179.0,125.4 179.1,125.5 Z',
  'BO': 'M274.9,114.5 272.9,114.9 271.4,115.8 268.8,117.0 266.9,117.4 267.3,116.3 257.8,119.0 250.4,120.8 248.6,121.8 247.4,121.9 246.1,121.5 244.9,122.5 235.2,125.3 230.2,127.3 221.1,128.6 218.8,128.1 217.5,127.3 216.8,125.2 213.1,125.4 209.5,125.3 207.3,127.5 206.4,128.6 205.4,129.3 202.6,129.5 199.2,128.9 197.0,128.0 196.1,126.7 195.0,125.3 191.5,124.8 190.5,125.1 188.5,126.4 185.4,126.5 182.6,126.7 179.1,125.5 179.0,125.4 178.5,126.9 175.9,128.3 174.4,130.6 173.5,133.3 173.8,134.6 174.5,136.6 175.9,137.4 177.6,140.8 178.4,142.8 179.4,145.7 179.8,147.7 179.9,148.9 178.5,151.2 176.8,152.2 173.6,153.3 170.3,153.3 168.5,153.2 168.4,153.4 167.9,154.2 168.1,155.6 168.5,156.7 168.4,158.2 167.2,159.0 167.2,159.8 167.6,161.0 167.7,163.3 166.8,166.2 166.7,169.8 167.0,171.8 168.3,174.8 170.8,177.6 171.7,179.6 169.9,189.3 169.5,192.4 169.0,194.4 169.2,195.7 167.1,197.5 165.3,197.3 161.6,197.8 160.1,199.5 159.8,201.3 159.5,205.8 159.2,207.4 159.5,210.3 162.1,212.4 163.3,213.0 164.3,214.2 163.8,216.5 162.5,220.4 162.2,222.4 162.1,224.2 162.1,225.3 163.9,228.3 164.6,228.7 167.3,230.1 168.8,230.7 171.1,231.2 173.1,231.4 173.6,231.9 172.8,234.3 177.2,234.2 198.3,234.0 206.4,233.8 206.2,232.8 206.5,232.1 207.2,231.6 207.8,231.3 207.9,230.5 207.5,229.7 207.5,228.6 208.4,227.0 208.8,226.1 208.4,225.3 207.9,224.6 208.7,223.7 208.4,223.1 209.1,217.9 208.9,216.3 209.6,215.0 214.6,215.2 215.6,214.8 216.5,213.9 218.6,213.7 220.0,213.7 220.9,214.3 222.3,214.8 224.5,214.2 227.1,213.6 228.4,212.7 229.0,211.2 229.4,209.8 230.4,207.6 231.6,203.4 232.5,202.3 233.2,200.4 232.5,197.1 232.5,195.5 232.2,193.9 231.4,191.5 232.3,189.5 233.4,187.8 234.6,187.3 236.5,184.4 238.2,182.2 238.5,181.6 238.3,180.7 238.4,179.6 239.0,178.9 240.2,178.4 241.2,178.2 242.3,178.2 243.4,177.9 244.2,177.3 244.6,176.5 243.4,172.5 243.4,170.2 244.3,168.8 244.6,168.1 246.7,167.2 247.8,166.6 248.8,166.5 250.4,165.4 252.0,165.1 253.4,164.3 254.3,164.4 255.3,164.6 260.5,157.4 261.0,154.6 261.2,151.5 261.4,150.7 261.9,150.1 262.6,149.4 263.8,148.8 264.3,148.0 264.8,146.0 264.9,144.9 264.7,143.9 264.4,143.4 263.8,143.3 262.6,142.8 261.7,142.1 261.2,141.4 261.0,140.7 260.8,140.3 260.7,139.9 259.1,138.6 262.4,132.2 262.5,130.2 262.8,129.9 264.5,128.9 265.2,128.0 266.4,127.8 267.6,128.4 268.2,128.8 269.8,129.1 270.8,129.6 271.6,129.0 272.4,127.4 273.0,125.8 272.7,123.5 273.6,121.7 273.8,120.8 274.5,119.7 275.2,118.4 274.9,114.5 Z',
  'DO': 'M168.4,153.4 166.6,153.4 165.1,153.4 163.3,152.9 161.9,153.1 160.4,153.0 158.4,153.3 156.7,153.2 153.6,153.1 151.6,153.4 149.5,151.9 148.5,150.9 144.1,151.6 142.3,154.4 140.6,155.4 138.2,156.7 135.6,157.3 121.7,158.1 121.4,157.7 121.1,160.3 121.5,165.7 122.2,167.9 122.1,169.4 121.7,170.9 121.9,172.9 121.8,175.6 122.2,177.9 122.3,179.6 121.5,181.8 120.7,183.0 120.5,185.0 121.1,186.1 121.5,187.6 122.1,188.5 122.5,188.1 123.3,188.3 124.4,197.0 125.1,198.6 129.5,204.5 132.0,206.6 134.4,209.2 135.3,210.9 136.4,212.6 136.5,214.4 137.1,216.3 137.0,221.2 137.5,229.2 137.1,242.1 137.4,243.3 137.6,244.5 139.8,244.7 143.8,244.4 146.7,243.5 148.0,243.1 150.4,243.9 152.7,245.7 154.4,247.1 156.9,247.2 158.3,248.0 160.0,249.8 161.7,250.8 163.5,251.8 165.4,251.9 167.2,252.5 168.7,252.7 170.8,252.9 172.4,252.3 173.4,251.7 174.0,251.2 173.6,250.3 173.1,248.5 174.0,246.7 173.8,241.2 173.3,240.0 172.7,237.0 172.3,235.8 172.3,234.6 172.8,234.3 173.6,231.9 173.1,231.4 171.1,231.2 168.8,230.7 167.3,230.1 164.6,228.7 163.9,228.3 162.1,225.3 162.1,224.2 162.2,222.4 162.5,220.4 163.8,216.5 164.3,214.2 163.3,213.0 162.1,212.4 159.5,210.3 159.2,207.4 159.5,205.8 159.8,201.3 160.1,199.5 161.6,197.8 165.3,197.3 167.1,197.5 169.2,195.7 169.0,194.4 169.5,192.4 169.9,189.3 171.7,179.6 170.8,177.6 168.3,174.8 167.0,171.8 166.7,169.8 166.8,166.2 167.7,163.3 167.6,161.0 167.2,159.8 167.2,159.0 168.4,158.2 168.5,156.7 168.1,155.6 167.9,154.2 168.4,153.4 Z',
  'CO': 'M172.8,234.3 172.3,234.6 172.3,235.8 172.7,237.0 173.3,240.0 173.8,241.2 174.0,246.7 173.1,248.5 173.6,250.3 174.0,251.2 173.4,251.7 172.4,252.3 170.8,252.9 168.7,252.7 167.2,252.5 165.4,251.9 163.5,251.8 161.7,250.8 160.0,249.8 158.3,248.0 156.9,247.2 154.4,247.1 152.7,245.7 150.4,243.9 148.0,243.1 146.7,243.5 143.8,244.4 139.8,244.7 137.6,244.5 137.4,243.3 137.3,243.2 137.1,244.5 137.4,247.0 139.4,250.0 138.6,251.7 137.7,253.1 137.4,255.7 137.1,256.5 137.1,257.9 137.7,258.6 138.0,265.4 138.0,275.9 137.8,286.1 138.2,291.7 138.5,293.8 138.0,295.0 138.3,300.6 138.3,302.8 142.1,303.4 145.0,303.3 155.2,305.3 159.6,307.1 161.8,307.8 165.6,309.8 169.4,310.6 171.4,310.8 173.2,311.1 174.9,311.2 176.0,311.7 177.2,312.1 179.6,313.2 181.4,315.1 181.9,315.5 183.5,315.9 185.1,315.6 185.9,315.3 186.8,315.0 187.3,313.9 188.5,311.9 189.6,311.3 190.2,310.6 190.6,309.9 190.5,308.7 190.1,307.3 190.2,306.4 190.4,305.6 190.8,304.8 191.1,303.7 200.0,303.3 205.8,303.0 206.2,293.3 205.6,292.7 204.8,292.0 204.2,290.7 203.5,289.7 203.0,288.1 203.9,285.9 204.0,282.8 204.3,279.9 204.7,277.7 205.3,276.2 205.2,273.0 206.3,271.4 206.5,270.7 206.8,269.3 206.8,268.2 206.1,266.9 205.3,265.3 204.4,262.4 204.4,259.2 205.4,255.0 206.5,253.2 207.1,251.5 207.3,250.0 207.1,248.3 207.2,246.1 207.1,244.3 206.9,242.7 206.8,241.4 206.5,240.6 206.8,240.1 206.7,239.3 207.0,237.4 206.7,236.9 206.4,233.8 198.3,234.0 177.2,234.2 172.8,234.3 Z',
  'AQ': 'M165.9,349.1 166.2,350.2 166.6,351.0 166.6,351.9 165.4,352.4 165.3,353.1 165.4,354.6 164.8,355.8 163.9,356.8 163.1,359.3 163.2,360.7 162.8,362.0 161.7,364.0 162.0,364.4 162.4,365.1 162.3,365.7 161.7,366.5 160.9,367.3 160.5,368.2 160.5,369.1 160.5,370.4 160.7,371.6 161.0,372.6 160.8,373.5 160.8,375.2 160.4,377.4 160.0,378.8 159.5,379.9 159.0,381.4 159.0,382.6 159.7,384.3 160.1,385.0 160.4,386.2 160.9,386.8 160.9,387.4 161.0,388.0 161.2,389.5 170.1,388.2 174.1,387.9 181.5,386.5 181.5,386.3 181.4,386.1 181.5,385.3 183.2,381.2 184.8,380.9 185.9,380.2 188.4,379.4 189.2,379.3 190.1,379.4 190.5,379.5 190.5,379.0 190.7,378.3 190.8,377.4 190.6,375.6 190.6,374.9 189.8,374.3 189.2,374.0 188.5,373.7 187.7,373.3 188.0,370.6 187.6,368.7 187.2,359.4 186.6,353.6 186.3,352.4 186.0,351.5 185.3,350.8 183.9,349.1 183.9,348.5 186.1,345.0 186.2,344.9 185.9,344.3 185.7,343.9 185.2,343.7 184.2,343.6 183.7,344.2 183.1,344.9 181.5,346.6 180.3,344.7 177.4,346.7 167.6,348.8 166.4,349.0 165.9,349.1 Z',
  'KO': 'M139.0,310.6 139.0,312.4 138.7,313.7 138.6,323.3 138.8,332.6 138.9,341.9 139.0,343.2 137.7,343.3 135.6,343.3 133.6,342.3 133.2,342.5 133.6,343.6 134.4,346.2 134.8,347.1 135.4,348.1 136.3,348.8 136.5,348.7 136.8,350.0 136.6,350.6 136.8,352.0 136.4,354.5 136.9,354.9 137.2,355.6 137.3,356.2 138.0,357.7 138.0,358.3 137.8,358.9 137.3,359.3 136.9,359.9 138.0,360.0 140.2,359.3 141.9,358.7 143.5,357.7 145.8,357.3 148.2,356.7 149.9,356.7 151.7,356.6 153.0,357.3 154.4,358.3 154.9,359.7 155.6,361.1 157.4,361.8 161.7,364.0 162.8,362.0 163.2,360.7 163.1,359.3 163.9,356.8 164.8,355.8 165.4,354.6 165.3,353.1 165.4,352.4 166.6,351.9 166.6,351.0 166.2,350.2 165.9,349.1 164.8,349.4 163.6,350.2 162.6,349.9 161.3,348.4 160.3,347.0 159.0,345.0 158.3,344.4 156.5,341.9 155.2,340.3 153.7,337.9 152.5,335.4 152.5,334.6 152.4,333.7 151.8,331.8 151.2,331.2 150.3,330.6 149.9,329.8 149.8,328.8 149.2,328.1 148.4,327.6 147.6,326.2 147.0,325.7 145.6,325.0 145.3,324.1 145.6,322.8 144.7,321.3 142.9,316.7 141.7,314.1 140.6,311.9 139.4,310.9 139.0,310.6 Z',
  'LI': 'M181.4,386.1 181.5,386.3 182.7,386.2 185.1,386.1 186.5,385.9 187.5,385.5 188.8,385.4 190.2,384.9 192.4,384.4 194.0,384.2 195.0,384.0 193.4,382.2 192.7,381.2 192.1,380.6 190.9,379.9 190.5,379.5 190.5,379.5 190.1,379.4 189.2,379.3 188.4,379.4 185.9,380.2 184.8,380.9 183.2,381.2 181.5,385.3 181.4,386.1 Z',
  'MO': 'M136.9,359.9 136.4,360.0 136.0,360.3 136.2,360.8 136.1,361.3 135.8,361.7 135.6,362.4 136.6,363.4 137.5,364.9 137.6,365.4 137.5,366.2 137.9,366.8 137.7,367.5 138.0,368.3 139.0,368.3 139.3,368.6 139.6,369.2 140.3,369.6 141.1,369.4 141.3,369.8 141.4,370.6 142.1,371.1 142.8,371.4 142.8,372.4 143.1,373.5 143.0,374.4 143.5,375.2 144.9,375.3 145.6,375.9 146.3,376.7 146.5,377.4 146.5,378.1 146.8,378.6 147.5,379.2 147.4,379.9 148.3,382.2 148.8,384.5 149.4,386.3 149.5,388.0 149.7,388.9 147.6,389.3 142.7,389.9 141.7,390.2 140.6,390.2 139.5,390.9 139.9,392.0 141.1,391.9 142.2,391.7 143.2,391.5 144.0,391.2 147.6,391.3 150.8,390.3 152.5,390.4 153.3,390.2 153.9,389.8 161.2,389.5 161.2,389.5 161.0,388.0 160.9,387.4 160.9,386.8 160.4,386.2 160.1,385.0 159.7,384.3 159.0,382.6 159.5,379.9 160.0,378.8 160.4,377.4 160.8,375.2 160.8,373.5 161.0,372.6 160.7,371.6 160.5,370.4 160.5,369.1 160.5,368.2 160.9,367.3 161.7,366.5 162.3,365.7 162.4,365.1 162.0,364.4 161.7,364.0 157.4,361.8 155.6,361.1 154.9,359.7 154.4,358.3 153.0,357.3 151.7,356.6 149.9,356.7 148.2,356.7 145.8,357.3 143.5,357.7 141.9,358.7 140.2,359.3 138.0,360.0 136.9,359.9 Z',
  'OU': 'M194.1,344.8 193.1,344.6 186.2,344.9 186.2,344.9 186.1,345.0 183.9,348.5 183.9,349.1 185.3,350.8 186.0,351.5 186.3,352.4 186.6,353.6 187.2,359.4 187.6,368.7 188.0,370.6 187.7,373.3 188.5,373.7 189.2,374.0 189.8,374.3 190.6,374.9 190.6,375.6 190.8,377.4 190.7,378.3 190.5,379.0 190.5,379.5 190.5,379.5 190.9,379.9 192.1,380.6 192.7,381.2 193.4,382.2 195.0,384.0 196.6,383.6 198.0,383.4 204.8,381.7 204.9,380.2 204.7,376.5 205.1,374.9 205.4,373.3 205.7,370.8 204.8,370.3 200.3,370.1 199.9,369.8 199.5,368.3 197.7,361.5 193.9,353.4 193.1,350.8 193.3,348.3 193.8,345.4 194.1,344.8 Z',
  'PL': 'M185.9,315.3 186.1,317.0 187.1,317.8 187.2,320.2 187.2,322.4 189.5,330.1 190.1,330.9 191.1,331.7 192.2,331.9 193.3,332.9 193.0,335.0 193.9,337.3 194.2,339.1 194.6,341.6 194.5,343.9 194.1,344.8 193.8,345.4 193.3,348.3 193.1,350.8 193.9,353.4 197.7,361.5 199.5,368.3 199.9,369.8 200.3,370.1 204.8,370.3 205.7,370.8 206.0,370.3 206.4,367.3 205.9,366.1 206.6,363.2 207.0,362.4 207.6,362.0 208.9,362.1 209.4,360.8 207.9,356.6 206.8,356.7 206.0,355.9 205.7,354.6 206.0,353.2 206.5,352.2 206.3,351.1 206.3,349.9 206.5,349.3 206.6,347.7 205.7,346.6 205.0,346.2 205.4,343.8 205.9,342.5 206.5,341.8 208.1,340.7 209.1,339.8 208.1,339.0 207.5,338.6 206.7,337.4 206.4,336.4 207.0,335.3 207.7,334.7 208.0,333.3 208.0,331.1 208.0,328.1 207.3,326.5 207.2,323.5 207.3,321.1 207.1,318.5 207.5,317.1 208.4,316.9 209.2,316.5 209.5,315.8 209.9,313.4 209.9,312.5 209.6,311.6 208.3,310.9 207.7,310.4 207.6,309.6 207.3,309.0 206.3,308.4 205.9,307.3 205.8,303.0 200.0,303.3 191.1,303.7 190.8,304.8 190.4,305.6 190.2,306.4 190.1,307.3 190.5,308.7 190.6,309.9 190.2,310.6 189.6,311.3 188.5,311.9 187.3,313.9 186.8,315.0 185.9,315.3 Z',
  'ZO': 'M138.3,302.8 138.8,310.6 139.0,310.6 139.4,310.9 140.6,311.9 141.7,314.1 142.9,316.7 144.7,321.3 145.6,322.8 145.3,324.1 145.6,325.0 147.0,325.7 147.6,326.2 148.4,327.6 149.2,328.1 149.8,328.8 149.9,329.8 150.3,330.6 151.2,331.2 151.8,331.8 152.4,333.7 152.5,334.6 152.5,335.4 153.7,337.9 155.2,340.3 156.5,341.9 158.3,344.4 159.0,345.0 160.3,347.0 161.3,348.4 162.6,349.9 163.6,350.2 164.8,349.4 165.9,349.1 166.4,349.0 167.6,348.8 177.4,346.7 180.3,344.7 181.5,346.6 183.1,344.9 183.7,344.2 184.2,343.6 185.2,343.7 185.7,343.9 185.9,344.3 186.2,344.9 186.2,344.9 193.1,344.6 194.1,344.8 194.5,343.9 194.6,341.6 194.2,339.1 193.9,337.3 193.0,335.0 193.3,332.9 192.2,331.9 191.1,331.7 190.1,330.9 189.5,330.1 187.2,322.4 187.2,320.2 187.1,317.8 186.1,317.0 185.9,315.3 185.1,315.6 183.5,315.9 181.9,315.5 181.4,315.1 179.6,313.2 177.2,312.1 176.0,311.7 174.9,311.2 173.2,311.1 171.4,310.8 169.4,310.6 165.6,309.8 161.8,307.8 159.6,307.1 155.2,305.3 145.0,303.3 142.1,303.4 138.3,302.8 Z',
};

/// Centroïdes de labels — IDENTIQUES à DEPT_LABELS (web).
const Map<String, List<double>> kDeptLabels = <String, List<double>>{
  'AL': <double>[216, 60],
  'AT': <double>[132, 101],
  'BO': <double>[217, 169],
  'DO': <double>[153, 201],
  'CO': <double>[177, 272],
  'AQ': <double>[174, 367],
  'KO': <double>[148, 344],
  'LI': <double>[188, 383],
  'MO': <double>[149, 374],
  'OU': <double>[193, 366],
  'PL': <double>[201, 334],
  'ZO': <double>[168, 329],
};

/// Échelle discrète 6 niveaux — IDENTIQUE à COLOR_SCALE (web).
const List<String> kColorScale = <String>[
  '#c6dbef',
  '#6baed6',
  '#3182bd',
  '#1d4fa5',
  '#0b2f73',
  '#071d4a',
];

/// Coordonnée SVG d'une commune (viewBox 0 0 360 400) — IDENTIQUE au web.
class CityCoord {
  final String name;
  final String dept;
  final double x;
  final double y;
  const CityCoord(this.name, this.dept, this.x, this.y);
}

/// Les 77 communes — IDENTIQUES à BENIN_CITIES (web).
const List<CityCoord> kBeninCities = <CityCoord>[
  CityCoord('Banikoara', 'AL', 190, 60),
  CityCoord('Kandi', 'AL', 216, 55),
  CityCoord('Gogounou', 'AL', 200, 80),
  CityCoord('Ségbana', 'AL', 240, 75),
  CityCoord('Bembèrèkè', 'AL', 210, 95),
  CityCoord('Kalalé', 'AL', 250, 115),
  CityCoord('Malanville', 'AL', 230, 25),
  CityCoord('Karimama', 'AL', 245, 30),
  CityCoord('Natitingou', 'AT', 125, 95),
  CityCoord('Tanguiéta', 'AT', 110, 75),
  CityCoord('Cobly', 'AT', 100, 85),
  CityCoord('Boukoumbé', 'AT', 95, 95),
  CityCoord('Matéri', 'AT', 105, 65),
  CityCoord('Kouandé', 'AT', 135, 100),
  CityCoord('Kérou', 'AT', 140, 80),
  CityCoord('Péhunco', 'AT', 125, 115),
  CityCoord('Toucountouna', 'AT', 120, 108),
  CityCoord('Parakou', 'BO', 220, 155),
  CityCoord('N\'Dali', 'BO', 200, 140),
  CityCoord('Bembèrèkè', 'BO', 225, 120),
  CityCoord('Sinendé', 'BO', 185, 130),
  CityCoord('Tchaourou', 'BO', 210, 180),
  CityCoord('Pèrèrè', 'BO', 235, 140),
  CityCoord('Glazoué', 'BO', 195, 170),
  CityCoord('Nikki', 'BO', 260, 95),
  CityCoord('Djougou', 'DO', 153, 190),
  CityCoord('Copargo', 'DO', 160, 175),
  CityCoord('Ouaké', 'DO', 135, 195),
  CityCoord('Bassila', 'DO', 140, 210),
  CityCoord('Savè', 'CO', 190, 240),
  CityCoord('Tchaourou', 'CO', 205, 245),
  CityCoord('Bantè', 'CO', 150, 270),
  CityCoord('Dassa-Zoumè', 'CO', 180, 255),
  CityCoord('Glazoué', 'CO', 195, 265),
  CityCoord('Ouèssè', 'CO', 210, 250),
  CityCoord('Savalou', 'CO', 165, 260),
  CityCoord('Ouessè', 'CO', 210, 250),
  CityCoord('Abomey', 'ZO', 160, 320),
  CityCoord('Bohicon', 'ZO', 170, 325),
  CityCoord('Agbangnizoun', 'ZO', 150, 330),
  CityCoord('Djidja', 'ZO', 145, 310),
  CityCoord('Covè', 'ZO', 155, 340),
  CityCoord('Zogbodomey', 'ZO', 160, 345),
  CityCoord('Za-Kpota', 'ZO', 175, 335),
  CityCoord('Zagnanado', 'ZO', 165, 348),
  CityCoord('Ouinhi', 'ZO', 180, 340),
  CityCoord('Cové', 'ZO', 155, 340),
  CityCoord('Aplahoué', 'KO', 145, 350),
  CityCoord('Djakotomey', 'KO', 135, 345),
  CityCoord('Klouékanmè', 'KO', 130, 355),
  CityCoord('Lalo', 'KO', 140, 360),
  CityCoord('Dogbo', 'KO', 135, 340),
  CityCoord('Toviklin', 'KO', 148, 345),
  CityCoord('Adja-Ouèrè', 'PL', 200, 340),
  CityCoord('Pobè', 'PL', 215, 330),
  CityCoord('Kétou', 'PL', 210, 310),
  CityCoord('Sakété', 'PL', 220, 345),
  CityCoord('Ifangni', 'PL', 225, 355),
  CityCoord('Porto-Novo', 'OU', 210, 370),
  CityCoord('Adjohoun', 'OU', 195, 355),
  CityCoord('Akpro-Missérété', 'OU', 200, 362),
  CityCoord('Adjarra', 'OU', 215, 360),
  CityCoord('Avrankou', 'OU', 220, 360),
  CityCoord('Bonou', 'OU', 195, 350),
  CityCoord('Dangbo', 'OU', 205, 355),
  CityCoord('Aguégués', 'OU', 225, 380),
  CityCoord('Sèmè-Kpodji', 'OU', 220, 375),
  CityCoord('Lokossa', 'MO', 130, 370),
  CityCoord('Athiémé', 'MO', 118, 368),
  CityCoord('Bopa', 'MO', 115, 385),
  CityCoord('Houéyogbé', 'MO', 120, 375),
  CityCoord('Comè', 'MO', 140, 380),
  CityCoord('Grand-Popo', 'MO', 105, 390),
  CityCoord('Allada', 'AQ', 165, 365),
  CityCoord('Zè', 'AQ', 190, 370),
  CityCoord('Toffo', 'AQ', 175, 360),
  CityCoord('Abomey-Calavi', 'AQ', 170, 370),
  CityCoord('Kpomassè', 'AQ', 155, 380),
  CityCoord('Ouidah', 'AQ', 145, 375),
  CityCoord('Sô-Ava', 'AQ', 178, 382),
  CityCoord('Tori-Bossito', 'AQ', 180, 375),
  CityCoord('Cotonou', 'LI', 190, 380),
];

/// Normalisation accents (équivalent NFD du web) — compare sans diacritiques.
String _stripAccents(String s) {
  const withA = 'àáâãäçèéêëìíîïñòóôõöùúûüýÿÀÁÂÃÄÇÈÉÊËÌÍÎÏÑÒÓÔÕÖÙÚÛÜÝ';
  const withB = 'aaaaaceeeeiiiinooooouuuuyyAAAAACEEEEIIIINOOOOOUUUUY';
  final StringBuffer b = StringBuffer();
  for (final int r in s.runes) {
    final String ch = String.fromCharCode(r);
    final int i = withA.indexOf(ch);
    b.write(i >= 0 ? withB[i] : ch);
  }
  return b.toString();
}

/// Port de findCityCoord (web) : exact → partiel → sans accents → 1re ville
/// du département. Retourne null si la ville est introuvable.
CityCoord? findCityCoord(String? cityName, [String? deptCode]) {
  if (cityName == null || cityName.isEmpty) return null;
  final String lower = cityName.trim().toLowerCase();
  if (lower.isEmpty) return null;
  for (final CityCoord c in kBeninCities) {
    if (c.name.toLowerCase() == lower) return c;
  }
  for (final CityCoord c in kBeninCities) {
    final String cn = c.name.toLowerCase();
    if (cn.contains(lower) || lower.contains(cn)) return c;
  }
  final String normInput = _stripAccents(lower);
  for (final CityCoord c in kBeninCities) {
    if (_stripAccents(c.name.toLowerCase()) == normInput) return c;
  }
  if (deptCode != null) {
    for (final CityCoord c in kBeninCities) {
      if (c.dept == deptCode) return c;
    }
  }
  return null;
}

/// Département par code (port de getDepartmentByCode).
DepartmentData? getDepartmentByCode(String code) {
  for (final DepartmentData d in kBeninDepartments) {
    if (d.code == code) return d;
  }
  return null;
}
