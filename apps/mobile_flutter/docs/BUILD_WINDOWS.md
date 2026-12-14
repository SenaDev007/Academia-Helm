# Academia Helm — Version Windows installable 🪟

> ⭐ 2026-12-13 — Même codebase Flutter que le mobile : `flutter build windows`
> produit l'app desktop, l'installateur Inno Setup la transforme en Setup.exe
> grand public. Le mobile (Android) reste inchangé — le shell desktop n'entre
> en jeu que sur Windows/macOS/Linux avec une fenêtre ≥ 720 px.

---

## 1. Prérequis (machine Windows, une seule fois)

| Outil | Version | Notes |
| --- | --- | --- |
| Windows | 10 (build 17763+) ou 11 | requis par le runner Flutter |
| Visual Studio 2022 | Community OK | workload **« Développement Desktop en C++ »** : MSVC v143, Windows 10/11 SDK, C++ CMake tools. Vérifier avec `flutter doctor -v` |
| Flutter SDK | ≥ 3.50 stable (celui du projet) | même installation que pour Android |
| Git | — | déjà présent |

```powershell
flutter doctor -v
# → [√] Visual Studio - develop Windows apps (Visual Studio Community 2022)
```

Si la ligne Visual Studio est absente ou marquée ✗ : relancer l'installateur
VS2022, cocher « Développement Desktop en C++ », re-vérifier.

## 2. Générer le dossier runner Windows (une seule fois)

Le dépôt ne contient volontairement pas `windows/runner/` (templates propres
à la version de Flutter). Sur la machine Windows, à la racine du projet
(`apps/mobile_flutter` ou selon votre layout local) :

```powershell
git pull
flutter create --platforms=windows --project-name academia_helm .
```

Cela crée `windows/` (runner C++, CMakeLists, icône par défaut) sans toucher
au code Dart ni à `android/`.

### Icône brandée

L'icône Windows multi-résolutions est déjà dans le dépôt :

```powershell
copy /Y assets\brand\app_icon.ico windows\runner\resources\app_icon.ico
```

## 3. Dépendances desktop

Ajoutées au `pubspec.yaml` (déjà committé) :

| Paquet | Rôle |
| --- | --- |
| `window_manager` | titre « Academia Helm », 1440×900 au lancement, min 1000×680, centré |
| `sqflite_common_ffi` + `sqlite3_flutter_libs` | SQLite via FFI sur Windows (moteur offline-first : cache, outbox, sync — inchangé) |
| `msix` (dev) | packaging Store/sideload, optionnel |

```powershell
flutter pub get
```

## 4. Lancer / tester en local

```powershell
flutter run -d windows
```

Points à vérifier (checklist QA) :

- [ ] Fenêtre « Academia Helm », 1440×900, centrée ; redimensionnable,
      jamais sous 1000×680
- [ ] Sidebar marine : sélection animée (pastille or + barre), hover souris,
      tooltips en mode compact
- [ ] Sidebar rétractable : chevron ou **Ctrl+B** ; état mémorisé au
      redémarrage ; rail automatique sous ~920 px de fenêtre
- [ ] Barres de défilement toujours visibles (thème desktop)
- [ ] Mode hors-ligne : débrancher le réseau → bandeau + writes en attente
      (SQLite FFI opérationnel)
- [ ] Notifications, profil (feuille profil), déconnexion
- [ ] Reduire la fenêtre sous 720 px de large → retour NavigationBar mobile

## 5. Build release + installateur (⭐ pipeline automatique)

```powershell
# Chaîne complète : version dynamique → build → ISCC → SHA-256 → manifests
powershell -ExecutionPolicy Bypass -File windows\build_installer.ps1

# Variantes :
#   -NoBuild   réutilise le build Release existant (itération rapide ISCC)
#   -Sign      signe l'installateur si HELM_PFX / HELM_PFX_PASSWORD sont définis
```

Sortie : `windows\installer\academia-helm_<version>_x64-setup.exe`
+ `latest.json` (manifest Tauri du canal NSIS) + `latest-metadata.json`
(taille + SHA-256 pour la page de téléchargement).

L'assistant d'installation est **brandé de bout en bout** : page Bienvenue
pleine page aux couleurs Academia Helm (`windows/installer/assets/`,
générés par `scripts/make_wizard_assets.py`), CGU officielles en RTF brandé
(générées par `scripts/generate_legal_rtf.py` depuis
`apps/web-app/public/legal/CGU.md` — même texte que le site), page
Lisez-moi, page personnalisée « L'essentiel en un coup d'œil », logo sur
toutes les pages. Ne pas éditer `windows/installer_version.iss` : il est
régénéré par le script.

Fallback manuel (debug) : `flutter build windows --release` puis
`iscc windows\installer.iss`.

### Alternative MSIX (Store / sideload signé)

```powershell
flutter pub run msix:create
```

Config dans `pubspec.yaml` (`msix_config:`) — `msix_version` est désormais
aligné automatiquement par le script sur la version du pubspec.

## 6. Bump de version (⭐ une seule ligne)

1. `pubspec.yaml` → `version: x.y.z+n` — **c'est tout** :
   `build_installer.ps1` propage la version vers `installer_version.iss`
   (lu par `installer.iss`) et `msix_version`, puis nomme l'installateur,
   calcule le SHA-256 et régénère les manifests.
2. Commit + push ; relancer `build_installer.ps1` pour livrer.

## 6b. Signature Authenticode (optionnelle, recommandée)

1. Obtenir un certificat de signature de code (OV) et le placer hors dépôt
   (ex. `C:\certs\academia-helm.pfx`).
2. Définir les variables d'environnement de la session :
   `setx HELM_PFX "C:\certs\academia-helm.pfx"` et
   `setx HELM_PFX_PASSWORD "…"` (jamais dans le dépôt).
3. `build_installer.ps1 -Sign` → génère `windows/signing.iss`
   (**gitignoré** — il contient le mot de passe) avec horodatage RFC 3161
   (DigiCert), compile `/DHELM_SIGN` et signe.
   → plus d'avertissement SmartScreen ; empreinte exposée sur la page de
   téléchargement en secours.

## 6c. Diffusion (affronter Logeco frontalement)

- Canal officiel : déposer
  `academia-helm_<v>_x64-setup.exe` dans
  `public/desktop/nsis/x86_64/files/` du site (ou sur
  `releases.academiahelm.com/desktop/nsis/x86_64/files/`) puis publier
  `windows/installer/latest.json` dans `…/x86_64/` (même convention Tauri
  que les coquilles historiques).
- Page de téléchargement grand public :
  `apps/web-app/public/desktop/download.html` (servie à
  `/desktop/download.html`) — responsive, brandée, lit
  `latest-metadata.json` (déposer le fichier à côté), affiche version,
  taille, date, empreinte SHA-256 copiable et FAQ SmartScreen.

## 7. Dépannage

| Symptôme | Cause / remède |
| --- | --- |
| `flutter doctor` : Visual Studio ✗ | workload Desktop C++ manquant |
| Crash au démarrage, log SQLite | `sqfliteFfiInit()` non exécuté — vérifier `main.dart` et `sqlite3.dll` dans le dossier Release (sqlite3_flutter_libs) |
| Google Fonts « Inter » non chargée hors-ligne | google_fonts télécharge à la première exécution puis met en cache ; si besoin de 100 % offline, bundler Inter en assets (amélioration prévue) |
| Deep link Google OTP | flux Android uniquement (`EventChannel` natif) ; sur Windows, la connexion Google passe par la PWA web — sans impact sur la saisie locale |
| `flutter create` écrase l'icône | re-copier `assets\brand\app_icon.ico` après (étape 2) |

## 8. Ce qui a été codé côté Dart (revue)

- `lib/core/desktop/desktop_platform.dart` — détection desktop + seuil 720 px
- `lib/shared/widgets/helm_desktop_scaffold.dart` — shell sidebar (sélecteur
  animé, hover, tooltips rail, rétractable persistant, Ctrl+B, footer profil)
- `lib/main.dart` — fenêtre (window_manager) + SQLite FFI
- `lib/core/theme/helm_theme.dart` — scrollbar desktop toujours visible
- `school_shell.dart` / `teacher_shell.dart` / `parent_shell.dart` — branchement
  conditionnel (mobile 100 % inchangé, vérifié par audit scripts/audit_widget_fields.py)

## 9. Polissage desktop du 2026-12-13 (motion + clavier + vitrine)

- `helm_motion.dart` — zoom d'approche desktop (0.985→1.0) sur les trois
  transitions de pages/modules ; mobile inchangé (fondu-glissé vertical).
- `helm_desktop_scaffold.dart` — **Ctrl+1..9** saut direct au module n-ième,
  **↑/↓/Début/Fin/Entrée** navigation sidebar avec anneau de focus or et
  défilement « suivre le focus ».
- `home_screen.dart` — vitrine publique : chaque bande enveloppée dans
  `Center > ConstrainedBox(maxWidth: 1180)` (les fonds continuent de baver
  pleine largeur) ; `login_screen.dart` — colonne centrée à 640.
  (Script de chirurgie : `scripts/adapt_desktop_screens.py`.)

## 7. ⭐ Mise à jour automatique des apps installées (canal « flutter », 2026-12-14)

Chaque nouveau build rend le setup **détectable par les apps déjà installées** :

| Étape | Outil | Résultat |
| --- | --- | --- |
| Manifeste | `windows/build_installer.ps1` (§5c) | `windows/installer/latest-flutter.json` — version, build, url, sha256, taille, notes |
| Publication | `node scripts/publish_windows_installer.mjs --push` | copie du setup + manifeste vers `apps/web-app/public/desktop/flutter/x86_64/` + commit/push (redéploiement Vercel) |
| Vérification | `lib/core/updates/windows_update_service.dart` | au démarrage + toutes les heures : `releases.academiahelm.com/desktop/flutter/x86_64/latest.json` vs version installée (`package_info_plus`) |
| Notification | `AppUpdateBannerHost` (`lib/app.dart`) | bandeau « Nouvelle version disponible — Télécharger » (une fois par session) |
| Installation | bouton « Installer et redémarrer » | SHA-256 vérifiée, setup Inno Setup `/SILENT /CLOSEAPPLICATIONS /RESTARTAPPLICATIONS` (mise à jour en place — GUID AppId stable), fermeture propre + relance |

### Pipeline complet (une seule commande par version)

```
# 1. bump pubspec.yaml (section 6) puis :
powershell windows/build_installer.ps1        # build + ISCC + manifests
node scripts/publish_windows_installer.mjs --push   # publication + push
git tag vX.Y.Z && git push origin vX.Y.Z      # option : CI GitHub (self-hosted)
```

La CI `.github/workflows/build-windows-installer.yml` (tags `v*` ou manuel)
refait toute la chaîne sur le runner Windows self-hosted et publie le setup
comme artefact de traçabilité.

### Notes
- Le canal est DISTINCT du manifeste Tauri (`/desktop/nsis/x86_64/latest.json`)
  : les deux apps (Tauri legacy et Flutter) coexistent sans conflit.
- Les headers no-store de `next.config.js` (`/desktop/:target/:arch/:version`)
  garantissent qu'un client ne voit jamais un manifeste périmé en cache.
- Échec réseau → silencieux, nouvelle tentative au prochain cycle (jamais
  bloquant) ; intégrité SHA-256 du manifeste vérifiée avant installation.
