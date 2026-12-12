# Academia Helm — Application mobile Flutter

Réécriture native Flutter de l'app mobile, **en parallèle** de la coquille
Capacitor existante (`apps/mobile`). La version web reste la référence
fonctionnelle unique : chaque module mobile est répliqué onglet par onglet,
en conformité stricte avec `apps/web-app`.

## Identité Play Store — STRICTEMENT IDENTIQUE à la version Capacitor

| Élément | Valeur |
|---|---|
| `applicationId` / namespace | `com.yehiortech.academiahelm` |
| Alias du keystore | `academiahelm` |
| Fichier de signature | `android/keystore.properties` + `android/app/academia-helm-release.keystore` |
| `minSdk` | **23** (valeur historique Capacitor — ne pas augmenter) |
| `targetSdk` / `compileSdk` | **36** — exigé par les plugins récents ET par le Play Store (targetSdk ≥ 36 depuis août 2026 ; il faut donc le paquet « SDK Platform 36 » dans le SDK Manager) |
| Version actuelle | celle de `pubspec.yaml` (ex. `version: 1.0.17+24` → versionCode 24 / versionName 1.0.17) |

> Le Play Store a refusé le versionCode 13 (« Le code de version 13 a déjà
> été utilisé ») → ce projet démarre à **14**. Pour la livraison suivante,
> incrémenter dans `pubspec.yaml` (ex. `version: 1.0.18+25`), etc.
> Le `android/app/build.gradle` lit automatiquement `flutter.versionCode`
> / `flutter.versionName` depuis `local.properties` (généré par l'outil
> Flutter à partir du pubspec).

## Prérequis de versions (chaîne Android)

| Outil | Version |
|---|---|
| SDK Flutter / Dart | Flutter stable récent (validé avec **3.50.2 / Dart 3.14.2**) — Dart ≥ **3.12** exigé (pdf 3.13.x). Sinon : `flutter upgrade` |
| Gradle (wrapper) | **9.5.0** — minimum exigé par Flutter 3.50.x (le plugin Flutter Gradle refuse ≤ 9.3.0) et par AGP 9.3.1 |
| Android Gradle Plugin (AGP) | **9.3.1** — exigé par Flutter 3.50.x (outils compilés contre la DSL AGP 9) |
| Kotlin Gradle Plugin | **2.2.20** |
| JDK | **21** requis par Gradle 9.5 / AGP 9.3 (javac présent — JDK complet, pas un JRE) |
| SDK Android | Platform **36** + Build-Tools **36** (compileSdk/targetSdk 36 : exigence Play Store depuis août 2026) |

> ⭐ 2026-12-13 (build 1.0.49+57) — montée de chaîne imposée par Flutter
> 3.50.x : Gradle 8.14.3 + AGP 8.11.1 n'ont PAS pu compiler (le plugin
> Flutter Gradle exige Gradle ≥ 9.3.1 et plante sur la DSL AGP 8.x :
> « ApplicationDefaultConfig / getDefaultConfig »). Nouvelle chaîne validée :
> Gradle **9.5.0** + AGP **9.3.1** + JDK **21** + Platform/Build-Tools **36**.
>
> ⭐ Miroirs Maven : `android/settings.gradle` et `android/build.gradle`
> déclarent les miroirs **Aliyun / Tencent** devant mavenCentral() — Maven
> Central et le Gradle Plugin Portal répondent parfois **HTTP 429** sur les
> IP partagées ; les miroirs reflètent exactement ces dépôts et Gradle essaie
> google() puis les miroirs AVANT mavenCentral(). Sans risque pour les
> machines locales : les artefacts sont identiques.
>
> Ces versions sont fixées dans `android/gradle/wrapper/gradle-wrapper.properties`
> et `android/settings.gradle`. Ne pas descendre en dessous des minimums,
> sinon le build échoue (« Minimum supported Gradle version is 9.5.0 »).

## Mise en place (Windows, une seule fois)

1. Installer le SDK Flutter stable + Android Studio (plugin Flutter/Dart).
2. Copier les secrets de signature depuis la version Capacitor :

   ```powershell
   copy apps\mobile\android\keystore.properties apps\mobile_flutter\android\keystore.properties
   copy apps\mobile\android\app\academia-helm-release.keystore apps\mobile_flutter\android\app\academia-helm-release.keystore
   ```

   Ces deux fichiers sont **gitignorés** — jamais commités.
3. Ouvrir `apps/mobile_flutter` dans Android Studio (ou terminal) :

   ```powershell
   cd apps\mobile_flutter
   flutter pub get
   ```

## Construire l'AAB signé (Play Store)

```powershell
cd apps\mobile_flutter
flutter build appbundle --release
```

Produit : `build\app\outputs\bundle\release\app-release.aab`
(sans `keystore.properties` le build reste debug-signé — ne pas livrer tel quel).

Vérifier la signature si besoin :

```powershell
& "$env:JAVA_HOME\bin\jarsigner.exe" -verify build\app\outputs\bundle\release\app-release.aab
```

Installer sur un appareil branché (test) :

```powershell
flutter install --release
```

## Architecture du projet

```
lib/
├── main.dart                 — bootstrap + style barre d'état
├── app.dart                  — MaterialApp + go_router (redirection par rôle)
├── core/
│   ├── constants/api_constants.dart   — endpoints (api.academiahelm.com/api)
│   ├── theme/helm_palette.dart        — palette officielle (navy/blue/gold…)
│   ├── theme/helm_theme.dart          — thème M3 + swatch dynamique tenant
│   ├── theme/helm_motion.dart         — durées/courbes (0.16/0.22/0.32 s)
│   ├── api/api_client.dart            — dio + Bearer + X-AH-Native-App + refresh single-flight
│   ├── api/api_exception.dart         — messages d'erreur FR (PORTAL_MISMATCH…)
│   ├── storage/session_store.dart     — tokens en Keystore sécurisée
│   ├── models/models.dart             — User/Tenant/PublicSchool/KPI consolidés
│   ├── auth/auth_controller.dart      — login, 2FA, resume, select-tenant, logout
│   ├── auth/role_portal_map.dart      — rôle → route d'accueil + libellés FR
│   └── auth/school_modules.dart       — modules par rôle (labels exacts web)
├── shared/widgets/           — HelmLogo animé, GradientButton, HelmCard…
└── features/
    ├── splash/               — splash navy + halo or pulsant
    ├── portal/               — 4 cartes portails + recherche d'école (bottom sheet)
    ├── auth/                 — connexion (3 onglets), 2FA TOTP, mot de passe oublié 3 étapes
    ├── promoteur/            — Vue stratégique groupe (KPIs consolidés animés)
    ├── school/               — shell école par rôle (drawer + bottom nav)
    ├── teacher/ parent/ platform/ — shells listés (portage à venir)
    └── public/               — pré-inscription (lien web officiel)
```

## Flux d'authentification (identique au web)

- `POST /api/auth/login` `{email, password, tenant_id, portal_type}` avec
  en-tête **`X-AH-Native-App: 1`** → refresh token **90 jours** (au lieu de 7).
- `requires2fa` → écran code 6 chiffres → `POST /api/auth/2fa/verify-login`.
- Promoteur multi-écoles : `GET /api/auth/available-tenants` puis
  `POST /api/auth/select-tenant {tenant_id}` (JWT enrichi + année académique).
- Access token 15 min → sur 401, refresh **single-flight** automatique puis relance.
- Sur 403 `PORTAL_MISMATCH` : message clair invitant au bon portail.

## Thème adaptatif par tenant

- À la sélection de l'école puis au login, l'app interroge
  `GET /api/public/schools/by-subdomain/{slug}` et applique
  `primaryColor`/`secondaryColor` à tout le thème (même mécanique que
  `useSchoolBranding` web). Palette de repli : navy `#0D3B85`, or `#F2C94C`.

## Feuille de route (portage module par module)

| # | Livraison | État |
|---|---|---|
| 1 | Fondations (thème, API, session, routing) | ✅ fait |
| 2 | Portail public + recherche d'école + connexion + 2FA + mot de passe oublié | ✅ fait |
| 3 | Vue stratégique promoteur (KPIs consolidés, entrée par établissement) | ✅ fait |
| 4 | Shells par rôle (directeur, secrétaire, secrétaire-comptable, comptable, surveillant, censeur, enseignant, parent, plateforme) | ✅ squelettes navigables |
| 5 | Tableau de bord école (PilotageDashboardV2 : KPIs, graphiques, alertes) | ✅ fait |
| 6 | Élèves & Scolarité (12 onglets web) | ✅ fait — 12/12 onglets (Tableau de Bord, Admissions, Inscriptions, Affectations & Mouvements, Liste des Élèves, Sorties & Abandons, Cartes Scolaires, Dossiers Élèves, Familles, Transferts & Mobilité, Certificats de Scolarité, Educmaster) |
| 7 | Finances & Économat (11 onglets web) | ✅ fait — 11/11 onglets (Tableau de Bord, Configuration des frais, Comptes élèves, Encaissements, Recouvrement, Dépenses, Clôture & Trésorerie, Multi-caisses, Rapports financiers, Contrôle & Audit, Paramétrage) + route dédiée `/app/finance/payments` du secrétaire-comptable. NB : le module web définit 11 sous-modules (la spec initiale « 14 » date d'avant la consolidation) |
| 8 | Examens, Notes & Bulletins (15 onglets) | ✅ fait — 15/15 onglets (Tableau de bord, Évaluations en cartes par classe, Saisie des notes, Validation, Déverrouillage, Registre des notes, Récapitulatif trimestriel EN, Bulletins avec workflow complet, Distinction, Procès-verbal, Promotion & Redoublement, Statistiques, Examens nationaux, Audit, Paramètres). Signature du directeur préchargée depuis /hr/director-signature (module Paramètres web) ; PDF officiels (PV, statistiques) générés côté backend et consultables sur le portail web |
| 9 | RH & Paie (12 onglets) | 🔜 |
| 10 | Organisation Pédagogique (11 onglets) | 🔜 |
| 11 | Helm Connect (chat) + notifications push (Firebase) | 🔜 |
| 12 | Vie Scolaire, Cantine, Shop, Site Institutionnel | 🔜 |

Chaque module est livré onglet par onglet, validé contre la version web.

## Module 5 — Tableau de pilotage (`lib/features/school/dashboard/`)

Réplique fidèle de `PilotageDashboardV2.tsx` (web), sections dans le même ordre :
KPI Cards → Mini KPIs → vue d'ensemble effectifs (+ détail par niveau) →
distribution des âges → effectifs par classe → répartition par sexe →
personnalisations de frais → analytics des notes → analyse ORION →
alertes actives → personnel → accès rapide.

Sources de données (identiques au web) :
- **NestJS direct** (`api.academiahelm.com/api`) : `/general/consolidated-report`,
  `/students/statistics`, `/finance/reports/kpi`, `/finance/reports/today`,
  `/orion/alerts`, `/academic-years/current`.
- **BFF web** (`academiahelm.com/api/dashboard/*`, agrégations partagées) :
  `overview`, `hr-overview`, `age-distribution`, `grade-analytics`,
  `tuition-personalizations`. Le BFF accepte le même Bearer token
  (`getProxyAuthHeaders` donne la priorité au header `Authorization`).

Chaque section se dégrade silencieusement en cas d'échec (comme les hooks
React Query du web) ; `academicYearId` provient du JWT enrichi par
`select-tenant` (secours : `/academic-years/current`).

## Module 6 — Élèves & Scolarité (`lib/features/school/students/`)

Réplique de `StudentsModulePage.tsx` — les **12 onglets du web** avec les
labels exacts : Tableau de Bord, Admissions, Inscriptions, Affectations &
Mouvements, Liste des Élèves, Sorties & Abandons, Cartes Scolaires,
Dossiers Élèves, Familles, Transferts & Mobilité, Certificats de
Scolarité, Educmaster.

**Portés (données réelles)** : Tableau de Bord (5 KPIs + répartition par
statut + sous-modules), Admissions (4 stats + chips filtres + cartes avec
badges exacts), Inscriptions (5 stats + arbre par classe officielle),
Liste des Élèves (recherche debouncée + pagination serveur + badges),
Sorties & Abandons (5 stats + filtre statut + `enrollmentScope=ALL`).

Endpoints : `/students/statistics`, `/students` (page
`{data,total,page,limit,totalPages}`), `/students/admissions` (tableau),
`/students/enrollments` (tableau), `/all-classes`,
`/academic-years/current`. Les 7 onglets restants affichent un espace
réservé et suivent au fil des itérations.
