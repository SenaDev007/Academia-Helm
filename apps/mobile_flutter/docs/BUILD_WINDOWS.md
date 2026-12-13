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

## 5. Build release + installateur

```powershell
flutter build windows --release

# Inno Setup 6 requis (https://jrsoftware.org/isdl.php)
iscc windows\installer.iss
```

Sortie : `windows\installer\AcademiaHelm-Setup-1.0.57.exe`
(installation Program Files, raccourcis menu démarrer/bureau optionnels,
désinstalleur propre — GUID AppId stable → mises à jour en place).

### Alternative MSIX (Store / sideload signé)

```powershell
flutter pub run msix:create
```

Config dans `pubspec.yaml` (`msix_config:`) — version à tenir en phase avec
`installer.iss` à chaque bump.

## 6. Bump de version

1. `pubspec.yaml` → `version: x.y.z+n`
2. `windows/installer.iss` → `#define MyAppVersion "x.y.z"`
3. `pubspec.yaml` → `msix_version: x.y.z.0`
4. Commit + push ; rebuild de l'installateur.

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
