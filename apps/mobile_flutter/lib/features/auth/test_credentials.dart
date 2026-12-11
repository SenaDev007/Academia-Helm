/// ============================================================================
/// IDENTIFIANTS DE TEST — TENANT DÉDIÉ « ACADEMIA HELM » (port mobile)
/// ============================================================================
///
/// Port fidèle de `apps/web-app/src/lib/auth/test-credentials.ts` : mêmes
/// comptes fictifs (patronyme HELM — Task 78), même mot de passe commun
/// (Task 77), même détection stricte du tenant de test (slug `academia-helm`,
/// UUID interne, nom d'école « Academia Helm »). Comme sur le web, le panneau
/// n'apparaît QUE pour ce tenant : les vraies écoles ne voient jamais ces
/// informations.
///
/// Source de vérité : apps/web-app/src/lib/auth/test-credentials.ts — ne pas
/// modifier ici sans mettre à jour le web (et réciproquement).
/// ============================================================================
library;

/// Slug canonique du tenant de test.
const String kTestTenantSlug = 'academia-helm';

/// Identifiant interne (UUID) du tenant de test.
const String kTestTenantUuid = '178d5b6b-d4f3-4246-bc8c-76a2e8fc2e4b';

/// Mot de passe commun à TOUS les comptes de test du tenant Academia Helm.
const String kTestPassword = 'HelmTest2026!';

/// Portail de connexion concerné (school / teacher / parent).
enum TestCredentialPortal { school, teacher, parent }

/// Un compte de test — même shape que le web.
class TestAccount {
  final TestCredentialPortal portal;
  final String roleLabel;
  final String name;
  final String identifier;
  final String identifierLabel;
  final String password;
  final String? note;
  const TestAccount({
    required this.portal,
    required this.roleLabel,
    required this.name,
    required this.identifier,
    required this.identifierLabel,
    required this.password,
    this.note,
  });
}

/// Comptes de test — liste IDENTIQUE au web (TEST_ACCOUNTS).
const List<TestAccount> kTestAccounts = <TestAccount>[
  // ── Portail École (email + mot de passe) ──
  TestAccount(
    portal: TestCredentialPortal.school,
    roleLabel: 'Promoteur',
    name: 'Recette Promoteur',
    identifier: 'recette.promoteur@academia-helm.test',
    identifierLabel: 'Email',
    password: kTestPassword,
  ),
  TestAccount(
    portal: TestCredentialPortal.school,
    roleLabel: 'Promoteur',
    name: 'Placide HELM',
    identifier: 'recette.promoteur2@academia-helm.test',
    identifierLabel: 'Email',
    password: kTestPassword,
  ),
  TestAccount(
    portal: TestCredentialPortal.school,
    roleLabel: 'Directeur (Maternelle / Primaire)',
    name: 'Recette Directeur',
    identifier: 'recette.directeur@academia-helm.test',
    identifierLabel: 'Email',
    password: kTestPassword,
  ),
  TestAccount(
    portal: TestCredentialPortal.school,
    roleLabel: 'Directrice (Maternelle / Primaire)',
    name: 'Damienne HELM',
    identifier: 'recette.directrice@academia-helm.test',
    identifierLabel: 'Email',
    password: kTestPassword,
    note:
        'Aussi connectable au Portail Enseignant avec le matricule AHE-26-00010.',
  ),
  TestAccount(
    portal: TestCredentialPortal.school,
    roleLabel: 'Secrétaire comptable',
    name: 'Recette Sec Comptable',
    identifier: 'recette.sec-comptable@academia-helm.test',
    identifierLabel: 'Email',
    password: kTestPassword,
  ),
  TestAccount(
    portal: TestCredentialPortal.school,
    roleLabel: 'Secrétaire comptable (Mat. / Prim.)',
    name: 'Sandra HELM',
    identifier: 'recette.sec-comptable2@academia-helm.test',
    identifierLabel: 'Email',
    password: kTestPassword,
    note:
        'Aussi connectable au Portail Enseignant avec le matricule AHE-26-00006.',
  ),
  TestAccount(
    portal: TestCredentialPortal.school,
    roleLabel: 'Comptable',
    name: 'Recette Comptable',
    identifier: 'recette.comptable@academia-helm.test',
    identifierLabel: 'Email',
    password: kTestPassword,
  ),
  TestAccount(
    portal: TestCredentialPortal.school,
    roleLabel: 'Enseignant — double casquette',
    name: 'Karim HELM',
    identifier: 'karim.helm@academia-helm.test',
    identifierLabel: 'Email',
    password: kTestPassword,
    note:
        'Aussi le Portail Enseignant avec le matricule AHE-26-00008.',
  ),
  TestAccount(
    portal: TestCredentialPortal.school,
    roleLabel: 'Enseignante — double casquette',
    name: 'Jade HELM',
    identifier: 'jade.helm@academia-helm.test',
    identifierLabel: 'Email',
    password: kTestPassword,
    note:
        'Aussi le Portail Enseignant avec le matricule AHE-26-00011.',
  ),

  // ── Portail Enseignant (matricule + mot de passe) ──
  TestAccount(
    portal: TestCredentialPortal.teacher,
    roleLabel: 'Enseignant',
    name: 'Éric HELM',
    identifier: 'AHE-26-00007',
    identifierLabel: 'Matricule',
    password: kTestPassword,
  ),
  TestAccount(
    portal: TestCredentialPortal.teacher,
    roleLabel: 'Enseignante',
    name: 'Nadège HELM',
    identifier: 'AHE-26-00009',
    identifierLabel: 'Matricule',
    password: kTestPassword,
  ),
  TestAccount(
    portal: TestCredentialPortal.teacher,
    roleLabel: 'Enseignant',
    name: 'Blaise HELM',
    identifier: 'AHE-P-26-00014',
    identifierLabel: 'Matricule',
    password: kTestPassword,
  ),
  TestAccount(
    portal: TestCredentialPortal.teacher,
    roleLabel: 'Directrice — double casquette',
    name: 'Damienne HELM',
    identifier: 'AHE-26-00010',
    identifierLabel: 'Matricule',
    password: kTestPassword,
    note:
        'Cumule direction et enseignement : aussi le Portail École par email.',
  ),
  TestAccount(
    portal: TestCredentialPortal.teacher,
    roleLabel: 'Secrétaire comptable — double casquette',
    name: 'Sandra HELM',
    identifier: 'AHE-26-00006',
    identifierLabel: 'Matricule',
    password: kTestPassword,
    note:
        'Cumule administration et enseignement : aussi le Portail École par email.',
  ),
  TestAccount(
    portal: TestCredentialPortal.teacher,
    roleLabel: 'Enseignant',
    name: 'Karim HELM',
    identifier: 'AHE-26-00008',
    identifierLabel: 'Matricule',
    password: kTestPassword,
  ),
  TestAccount(
    portal: TestCredentialPortal.teacher,
    roleLabel: 'Enseignante',
    name: 'Jade HELM',
    identifier: 'AHE-26-00011',
    identifierLabel: 'Matricule',
    password: kTestPassword,
  ),

  // ── Portail Parent / Élève (téléphone, connexion directe) ──
  TestAccount(
    portal: TestCredentialPortal.parent,
    roleLabel: 'Parent',
    name: 'Pascal HELM',
    identifier: '+229 97 00 00 01',
    identifierLabel: 'Téléphone',
    password: kTestPassword,
    note:
        'Connexion : téléphone + mot de passe (identifiants envoyés via Élèves → Familles → Création de compte).',
  ),
  TestAccount(
    portal: TestCredentialPortal.parent,
    roleLabel: 'Parent',
    name: 'Odile HELM',
    identifier: '+229 97 00 00 02',
    identifierLabel: 'Téléphone',
    password: kTestPassword,
    note:
        'Connexion : téléphone + mot de passe (identifiants envoyés via Élèves → Familles → Création de compte).',
  ),
];

/// Port de `isTestCredentialsTenant` (web) — correspondance STRICTE sur des
/// mots ENTIERS : « academia-helms » ou « academia-helm-examens » ne matchent
/// PAS. Accepte indifféremment slug, UUID, id ou nom d'école.
bool isTestCredentialsTenant(String? candidate) {
  if (candidate == null) return false;
  final String raw = candidate.trim().toLowerCase();
  if (raw.isEmpty) return false;

  // Slug exact (« academia-helm », « Academia Helm », « ACADEMIA.HELM »…)
  final String compact = raw.replaceAll(RegExp(r'[\s\-_.]+'), '');
  if (compact == 'academiahelm') return true;

  // UUID interne exact
  final String uuidCompact =
      kTestTenantUuid.replaceAll(RegExp(r'[\s\-_.]+'), '');
  if (compact == uuidCompact) return true;

  // Nom d'école contenant les mots entiers « academia » + « helm » adjacents
  // (« École Academia Helm » ✓ ; « Academia Helms », « Academia-Helm-Examen » ✗)
  if (RegExp(r'(^|[^a-z0-9à-ÿ])academia[\s\-_.]+helm($|[^a-z0-9à-ÿ])')
      .hasMatch(raw)) {
    return true;
  }
  return false;
}

/// Comptes de test pour un portail donné — port de `getTestAccounts`.
List<TestAccount> getTestAccounts(TestCredentialPortal? portal) {
  if (portal == null) return kTestAccounts;
  return kTestAccounts
      .where((TestAccount a) => a.portal == portal)
      .toList();
}
