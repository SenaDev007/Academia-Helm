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

> ⭐ **Message Play Console « L'affichage de bord à bord ne sera peut-être
> pas disponible pour tous les utilisateurs » (action recommandée) :** ce
> message générique est affiché à TOUTES les apps ciblant Android 15+ (API
> 35/36) — l'edge-to-edge est forcé par le système sur Android 15+, et les
> utilisateurs d'Android ≤ 14 ne le voient que si l'app l'active elle-même.
> **Academia Helm coche déjà les deux cases** : opt-in explicite
> `SystemUiMode.edgeToEdge` dans `lib/main.dart` (correctif 2026-12-16 du
> retour « barre d'état invisible sur fond navy »), `SafeArea` /
> `MediaQuery.padding` dans les 51 écrans et les shells navy. C'est un avis
> informatif, PAS un défaut de conformité : rien à corriger, ne pas
> tenter `windowOptOutEdgeToEdgeEnforcement` (ignoré depuis targetSdk 36).

## Prérequis de versions (chaîne Android)

| Outil | Version |
|---|---|
| SDK Flutter / Dart | Flutter stable récent (validé avec **3.50.2 / Dart 3.14.2**) — Dart ≥ **3.12** exigé (pdf 3.13.x). Sinon : `flutter upgrade` |
| Gradle (wrapper) | **9.5.0** — minimum exigé par Flutter 3.50.x (le plugin Flutter Gradle refuse ≤ 9.3.0) et par AGP 9.3.1 |
| Android Gradle Plugin (AGP) | **9.3.1** — exigé par Flutter 3.50.x (outils compilés contre la DSL AGP 9) |
| Kotlin Gradle Plugin | **2.3.20** (déclaré `apply false` — filet de sécurité ; avec `android.builtInKotlin=true`, AGP 9 compile le Kotlin en natif et le KGP n'est plus appliqué par l'app) |
| JDK | **21** requis par Gradle 9.5 / AGP 9.3 (javac présent — JDK complet, pas un JRE) |
| SDK Android | Platform **36** + Build-Tools **36** (compileSdk/targetSdk 36 : exigence Play Store depuis août 2026) |

> ⭐ 2026-12-13 (build 1.0.65+73) — MIGRATION BUILT-IN KOTLIN + PLUGINS
> KGP-FREE : l'outillage Flutter 3.47+ avertissait « your project's Kotlin
> version (2.2.20) will soon be dropped, upgrade to at least 2.3.20 » et
> « plugins that apply KGP: share_plus, shared_preferences_android — future
> versions of Flutter will fail to build ». Corrections :
>   • `android.builtInKotlin=true` (le migrateur Flutter avait posé `false`),
>     plugin `kotlin-android` RETIRÉ de `app/build.gradle` et bloc
>     `kotlinOptions{}` supprimé (jvmTarget hérite de `targetCompatibility`
>     Java 11 — cf. developer.android.com/build/migrate-to-built-in-kotlin) ;
>   • `share_plus` 10.1.4 → **13.3.1** (Built-in Kotlin support) ;
>   • `shared_preferences_android` 2.4.11 → **2.5.5** via `shared_preferences`
>     2.5.6 + contrainte directe (migré Built-in Kotlin / AGP 9) ;
>   • `file_picker` 8.1.6 → **13.6.3** (API statique `FilePicker.pickFiles`,
>     retour `List<PlatformFile>` non-nullable, octets via `readAsBytes()`),
>     8 sites d'appel migrés ;
>   • `flutter_secure_storage` 9.2.2 → **10.3.4** (alignement win32 6.x) —
>     les sessions v9 sont auto-migrées vers les chiffreurs maison à la
>     première lecture (aucune déconnexion forcée).
> Pile verrouillée compatible Flutter 3.47+ (Dart 3.13) et 3.50.x (Dart 3.14).
> vérifié : `flutter analyze` 0 erreur + `flutter build bundle --release` OK.
>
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
> ⭐ Miroir de la distribution Gradle (2026-12-13) : le zip du wrapper
> (`gradle-9.5.0-bin.zip`, ~140 Mo) est téléchargé depuis le **miroir
> Tencent** (`mirrors.cloud.tencent.com/gradle/`). Raison : depuis fin 2026,
> `services.gradle.org` redirige le zip vers **GitHub Releases** (HTTP 307)
> ; sur les réseaux lents cette redirection stalle et chaque tentative de
> build attend 120 s puis échoue (« Timeout of 120000 reached waiting for
> exclusive access to file …gradle-9.5.0-bin.zip »). Le miroir Tencent sert
> le même fichier en direct, sans redirection. `networkTimeout=120000`
> tolère en plus les connexions lentes pendant ce téléchargement.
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
flutter build appbundle --release --obfuscate --no-tree-shake-icons --split-debug-info=build\dart-symbols
```

⭐ **Depuis 1.0.120+128 (2026-12-23)**, la commande embarque l'obfuscation du
code Dart :

| Option | Rôle |
|---|---|
| `--obfuscate` | Obfusque les symboles **Dart** (libapp.so) — noms de classes/fonctions illisibles dans le snapshot. La protection métier (moteur finance, sessions) n'est plus rétro-ingénierable depuis l'AAB. |
| `--split-debug-info=build\dart-symbols` | Range les fichiers de symboles hors de l'AAB. **Conserver le dossier correspondant à chaque version publiée** (archiver par version, ex. `dart-symbols-1.0.120+128`) : c'est la SEULE façon de re-lire une stack trace Dart obfusquée (`flutter symbolize -d <dossier> -s <trace>`). |
| `--no-tree-shake-icons` | Requis par sécurité : certaines versions de Flutter refusent d'associer l'obfuscation au tree-shaking des icônes Material (échec `--obfuscate and --tree-shake-icons are not supported at the same time`). Coût : ~1 Mo de plus dans l'AAB. |

⭐ **Obfuscation DEX (R8) — active depuis 1.0.120+128.** La partie
Java/Kotlin (AndroidX, plugins) est désormais shrink + obfusquée + optimisée
par R8 : `minifyEnabled true` + `shrinkResources true` +
`proguardFiles(proguard-android-optimize.txt, proguard-rules.pro)` dans
`android/app/build.gradle`, règles maison dans
`android/app/proguard-rules.pro`. Motivation : alerte Play Console
« **Optimisation du code DEX inférieure à notre seuil — Obscurcissement
1 % (< 25 %), à corriger d'ici févr. 2027** » (les builds ≤ 1.0.119+127
partaient avec R8 désactivé, défaut historique de Flutter).

> Après téléversement, la métrique Play Console (release → Rapport
> préliminaire / Qualité de l'app → « Optimisation du code DEX ») doit
> passer l'obfuscation au-dessus de 25 % (constat typique post-R8 :
> 40–80 % selon les keep rules). Le fichier `mapping.txt` (inclut
> automatiquement dans l'AAB) permet à Play de re-tracer les crashs natifs.

**Dépannage R8** : en cas d'échec de build `Missing class …` (référence
spéculative d'une librairie jamais appelée à l'exécution), ajouter la ligne
`-dontwarn <classe.manquante>` dans `android/app/proguard-rules.pro`
(section dédiée en bas du fichier), puis relancer. En cas de crash natif
`ClassNotFoundException` / `NoSuchMethodError` après publication (rare —
réflexion non couverte par les consumer rules), identifier la classe dans
`build/app/outputs/mapping/release/mapping.txt` et ajouter un
`-keep class …` correspondant, puis repousser une nouvelle version.

Produit : `build\app\outputs\bundle\release\app-release.aab`
(sans `keystore.properties` le build ÉCHOUE volontairement en quelques
secondes avec le chemin attendu dans le message — plus aucun AAB
debug-signé silencieux possible, cf. §Signature Play Store).

Vérifier la signature si besoin :

```powershell
& "$env:JAVA_HOME\bin\jarsigner.exe" -verify build\app\outputs\bundle\release\app-release.aab
```

Installer sur un appareil branché (test) :

```powershell
flutter install --release
```

## Signature Play Store — quelle clé ? (incident 2026-12-13, màj 2026-12-14)

Un AAB debug-signé (`39:9E:E6:…`, produit sans `keystore.properties`) a été
rejeté par Play Console. **La clé attendue est unique et non négociable :**

| Clé | SHA-1 | Statut |
|---|---|---|
| `academia-helm-release.keystore` (alias `academiahelm`) | `91:52:30:0A:54:EA:E0:77:54:8E:EA:6A:2F:35:BC:58:04:30:00:77` | ✅ attendue par Play — cf. `apps/mobile/PLAY-STORE.md` §3.1 |
| Build sans keystore (debug) | `39:9E:E6:…` | ❌ rejetée |
| `upload-keystore.jks` retrouvé chez le promoteur (alias `upload`) | `62:2D:7C:D4:86:49:AB:83:DC:4B:9B:5A:85:A6:7C:B9:B2:A3:BA:F1` | ❌ clé d'un ancien projet mobile (`apps/mobile-app`/`helm_connect`), PAS la clé Play |

> ⭐ **RÉSOLUTION 2026-12-14 — MOT DE PASSE RETROUVÉ ET VALIDÉ (Route A active).**
> Les fichiers d'origine ont été re-transmis par le promoteur :
> `README-SIGNING.txt` + `keystore.properties` (le kit de génération du
> 2026-10-25). Vérifié par keytool **silencieusement** (aucun secret affiché) :
> - `keystore.properties` d'origine (champ `storePassword`) **OUVRE**
>   `academia-helm-release.keystore` ✓ (alias `academiahelm`,
>   `PrivateKeyEntry`, DN conforme) — le mot de passe était donc bien dans
>   le kit livré à l'époque, pas dans `mot-de-passe-keystore.txt` (vérifié
>   par keytool ensuite : celui-ci n'ouvre AUCUN des deux keystores —
>   cf. rejet du 2026-12-14 ci-dessous) ;
> - empreinte **SHA-1 = `91:52:30:0A:54:EA:E0:77:54:8E:EA:6A:2F:35:BC:58:
>   04:30:00:77`** = **exactement** l'empreinte attendue par Play Console ✓ ;
> - SHA-256 = `21:24:E3:6E:…` = empreinte documentée du README d'origine ✓
>   (App Links / assetlinks.json inchangés).
>
> **Procédure finale** (détail pas à pas dans le livrable
> `download/route-a-kit/LISEZMOI-ROUTE-A.md`) :
> 1. copier `keystore.properties` → `apps\mobile_flutter\android\`
>    et `academia-helm-release.keystore` →
>    `apps\mobile_flutter\android\app\` (les deux gitignorés) ;
> 2. vérifier le SHA-1 avec keytool (commande dans le LISEZMOI) ;
> 3. `flutter build appbundle --release` ;
> 4. téléverser le `.aab` — Play Console doit afficher `91:52:30:0A:…`.
>
> Ne JAMAIS coller le mot de passe dans la conversation : il ne vit que
> dans le `keystore.properties` local (gitignoré) et votre gestionnaire de
> mots de passe.

⚠️ Un `.jks` nommé `upload-keystore.jks` à la racine d'un ancien projet n'est
PAS la clé Play — toujours vérifier le SHA-1 avec keytool avant tout build.

### Rejet du 2026-12-14 — même empreinte `39:9E:E6:…`, deux causes locales

La copie locale de `keystore.properties` du promoteur était **éditée** :

1. **Chemin faux** : son en-tête (époque Capacitor) indiquait
   `apps/mobile/android/` — Gradle lit exclusivement
   `apps/mobile_flutter/android/keystore.properties` (`rootProject.file`),
   donc fichier invisible → signature debug → rejet Play.
2. **`storePassword` remplacé** : la copie contenait le mot de passe de
   l'ancien projet (vérifié par keytool : il ouvre `upload-keystore.jks`
   et est **refusé** par `academia-helm-release.keystore`). Le keystore de
   release utilise **le même mot de passe pour store et key**
   (README-SIGNING.txt) — donc `storePassword` = valeur du champ
   `keyPassword` de la même copie (déjà correcte chez le promoteur).

**Correctif** : recopier le `keystore.properties` du kit **verbatim, sans
aucune édition** (à défaut : `storePassword` := valeur du `keyPassword`
déjà correct), supprimer toute copie traînante sous `apps\mobile\android\`,
`flutter clean`, rebuild, puis vérifier le SHA-1 de l'AAB
(`keytool -printcert -jarfile …` = `91:52:30:0A:…`) avant téléversement.

## Dépannage build — verrous Gradle

### Cas 1 — « Timeout of 120000 reached waiting for exclusive access »

Erreur type lors du build :

```
Exception in thread "main" java.lang.RuntimeException: Timeout of 120000
reached waiting for exclusive access to file:
C:\Users\<user>\.gradle\wrapper\dists\gradle-9.5.0-bin\…\gradle-9.5.0-bin.zip
[!] Gradle threw an error while downloading artifacts from the network.
```

Ce n'est **pas un bug du code** : un téléchargement précédent du zip Gradle
s'est interrompu (réseau lent + redirection GitHub Releases) et chaque
nouvelle tentative attend la libération du verrou sur le fichier, puis
abandonne après 120 s. Le message « error while downloading artifacts » de
Flutter est générique — la vraie cause est ce verrou.

Procédure de déblocage (CMD Windows, une seule fois) :

```bat
:: 1. Fermer Android Studio, puis tuer tout processus Java/Gradle restant
taskkill /F /IM java.exe

:: 2. Supprimer le téléchargement incomplet (~140 Mo, il se re-télécharge)
rmdir /S /Q "C:\Users\USER\.gradle\wrapper\dists\gradle-9.5.0-bin"

:: 3. Nettoyer le projet puis reconstruire UNE seule fois
cd /d <chemin_du_dépôt>\apps\mobile_flutter
flutter clean
flutter build apk --release
```

Règles d'or :
- **Un seul build à la fois** — ne pas relancer pendant que le premier
  télécharge (c'est exactement ce qui déclenche le verrou).
- Ne pas interrompre le premier build : le téléchargement du zip Gradle via
  le miroir Tencent peut prendre plusieurs minutes en connexion lente ;
  ensuite il est mis en cache dans `C:\Users\<user>\.gradle\wrapper\dists\`
  et tous les builds suivants démarrent instantanément.
- Si un ancien dossier `gradle-9.5.0-bin` (source du verrou) traîne encore,
  l'étape 2 le supprime et libère l'espace disque.

Si malgré tout le téléchargement échouait depuis le miroir Tencent,
remettre temporairement l'URL officielle dans
`android/gradle/wrapper/gradle-wrapper.properties` :
`distributionUrl=https\://services.gradle.org/distributions/gradle-9.5.0-bin.zip`

### Cas 2 — « Timeout waiting to lock build logic queue » (verrou projet)

Après le premier déblocage (distribution téléchargée avec succès), un
second verrou peut apparaître, cette fois **dans le projet** :

```
Timeout waiting to lock build logic queue. It is currently in use by another process.
Owner PID: 17296
Lock file: ...\apps\mobile_flutter\android\.gradle\noVersion\buildLogic.lock
```

Cause : un processus vivant détient déjà le verrou du projet — daemon
Gradle **zombie** resté d'un build interrompu (ils survivent ~3 h), ou
**Android Studio** qui re-synchronise le projet en arrière-plan pendant
que le build tourne en ligne de commande.

Procédure (CMD Windows) :

```bat
:: 1. Voir quel est ce processus (optionnel)
tasklist /FI "PID eq 17296"

:: 2. Fermer Android Studio COMPLÈTEMENT, puis tuer tous les JVM restants
taskkill /F /IM java.exe
taskkill /F /IM dart.exe
:: au cas où le PID propriétaire survivrait (erreur bénigne s'il est déjà mort)
taskkill /F /PID 17296

:: 3. Supprimer les verrous locaux du projet (gitignoré, recréé à chaque build)
rmdir /S /Q "C:\Users\<user>\AndroidStudioProjects\Academia-Helm\apps\mobile_flutter\android\.gradle"

:: 4. Nettoyer puis reconstruire UNE seule fois
cd /d C:\Users\<user>\AndroidStudioProjects\Academia-Helm\apps\mobile_flutter
flutter clean
flutter build apk --release
```

⚠️ **CMD ≠ PowerShell** : le bloc ci-dessus utilise la syntaxe CMD
(`rmdir /S /Q`, `cd /d`). Dans une console **PowerShell** (invite `PS C:\…`),
utiliser les équivalents natifs — `rmdir /S /Q` y échoue silencieusement :

```powershell
# 1. Tuer tous les JVM/daemons restants (« ERROR: not found » = bénin)
taskkill /F /IM java.exe
taskkill /F /IM dart.exe
taskkill /F /PID 17296   # PID du Owner affiché dans l'erreur Gradle

# 2. Supprimer les verrous locaux du projet (syntaxe PowerShell !)
Remove-Item -Recurse -Force "C:\Users\<user>\AndroidStudioProjects\Academia-Helm\apps\mobile_flutter\android\.gradle"

# 3. Nettoyer puis reconstruire
Set-Location "C:\Users\<user>\AndroidStudioProjects\Academia-Helm\apps\mobile_flutter"
flutter clean
flutter build apk --release
```

**Plan B infaillible** : redémarrer Windows (tous les daemons zombies et
verrous disparaissent), puis IMMÉDIATEMENT après le redémarrage, sans
ouvrir Android Studio, exécuter dans PowerShell les étapes 2 et 3 du bloc
PowerShell ci-dessus (Remove-Item puis flutter clean + build).

À retenir :
- `flutter clean` ne supprime PAS `android\.gradle` — l'étape 3 est
  nécessaire pour ce verrou-là.
- La distribution Gradle est déjà en cache à ce stade : les builds
  suivants n'attendent plus le téléchargement des ~140 Mo.
- Ne jamais lancer un build CLI pendant qu'Android Studio a le projet
  ouvert (sa sync Gradle en arrière-plan prend le même verrou). Un seul
  environnement de build à la fois.

### Cas 3 — « Unexpected lock protocol found in lock file. Expected 3, found 0 » (verrou de cache corrompu)

Erreur type lors du build — la configuration échoue très vite (sous 1 min,
avant toute compilation Dart) sur un sous-projet plugin :

```
A problem occurred configuring project ':flutter_plugin_android_lifecycle'.
> Unexpected lock protocol found in lock file. Expected 3, found 0.
> java.lang.NullPointerException (no error message)
BUILD FAILED in 44s
```

Ce n'est **pas un bug du code** : un fichier `.lock` du cache Gradle a été
créé mais son en-tête de protocole n'a jamais été écrit (fichier 0 octet —
d'où « found 0 »). Scénario typique : un build précédent a été interrompu
brutalement (`taskkill /F /IM java.exe` pendant que le daemon détenait le
verrou, Ctrl+C, coupure, plantage Windows). Le `NullPointerException` qui
suit n'est qu'une conséquence — Gradle s'attend à un verrou lisible et tombe
sur un fichier vide.

Différence avec les cas 1 et 2 : le verrou corrompu ne se trouve **ni dans
le projet, ni dans la distribution**, mais dans le **cache global**
(`C:\Users\<user>\.gradle\caches`) ou dans le **dossier Gradle d'un plugin
pub** (`%LOCALAPPDATA%\Pub\Cache\hosted\pub.dev\<plugin>\android\.gradle`).
Le nettoyage du Cas 2 (projet seul) ne suffit donc pas ici.

Procédure (PowerShell — fermer Android Studio d'abord) :

```powershell
# 1. Tuer tous les JVM/daemons restants (« ERROR: not found » = bénin)
taskkill /F /IM java.exe
taskkill /F /IM dart.exe

# 2. Supprimer les fichiers .lock vides/corrompus du cache global Gradle
Get-ChildItem "$env:USERPROFILE\.gradle" -Recurse -Filter *.lock -ErrorAction SilentlyContinue |
  Where-Object { $_.Length -eq 0 } | Remove-Item -Force

# 3. Supprimer le journal de cache (reconstruit automatiquement)
Remove-Item -Recurse -Force "$env:USERPROFILE\.gradle\caches\journal-1" -ErrorAction SilentlyContinue

# 4. Supprimer le .gradle du projet (recréé à chaque build)
Remove-Item -Recurse -Force "C:\Users\USER\AndroidStudioProjects\Academia-Helm\apps\mobile_flutter\android\.gradle" -ErrorAction SilentlyContinue

# 5. Supprimer les .gradle des plugins pub (source de l'erreur :flutter_plugin_android_lifecycle)
Get-ChildItem "$env:LOCALAPPDATA\Pub\Cache\hosted" -Directory -ErrorAction SilentlyContinue | ForEach-Object {
  Get-ChildItem $_.FullName -Directory -ErrorAction SilentlyContinue | ForEach-Object {
    Remove-Item -Recurse -Force (Join-Path $_.FullName "android\.gradle") -ErrorAction SilentlyContinue
  }
}

# 6. Nettoyer puis reconstruire UNE seule fois
Set-Location "C:\Users\USER\AndroidStudioProjects\Academia-Helm\apps\mobile_flutter"
flutter clean
flutter build apk --release
```

**Plan B** : redémarrer Windows, puis immédiatement après (sans ouvrir
Android Studio) exécuter les étapes 2 à 6 ci-dessus.

**Dernier recours** (uniquement si l'erreur persiste) : raser tout le cache
Gradle — les dépendances se re-téléchargent (le miroir Tencent est déjà
configuré, prévoir 5–15 min selon le réseau) :

```powershell
Remove-Item -Recurse -Force "$env:USERPROFILE\.gradle\caches" -ErrorAction SilentlyContinue
```

À retenir :
- Un `taskkill /F` sur java.exe pendant un build en cours est la première
  cause de ce verrou : privilégier `cd android ; .\gradlew.bat --stop`
  pour arrêter les daemons proprement.
- Si Android Studio affiche le message « Flutter Fix — AGP 9 / newDsl » en
  fin d'échec : il est sans objet ici — `gradle.properties` posait déjà
  `android.newDsl=false` et `android.builtInKotlin=true` (commit 1544c389).
  La cause racine de l'échec reste le verrou corrompu.

#### Cas 3-bis — la purge ci-dessus n'a rien changé

Si l'erreur « Expected 3, found 0 » réapparaît après la purge complète, il
reste trois explications possibles, à éliminer dans l'ordre :

**(a) Le verrou n'était PAS de taille 0** — le filtre `{ $_.Length -eq 0 }`
ne vise que les fichiers vides, or un verrou interrompu en cours d'écriture
peut contenir des octets parasites (protocole lu = 0 quand même). Purger
sans filtre, avec retour visuel pour repérer ce qui refuse d'être supprimé :

```powershell
# Tous les .lock du cache Gradle, sans condition de taille (recréés par Gradle)
Get-ChildItem "$env:USERPROFILE\.gradle" -Recurse -Filter *.lock -ErrorAction SilentlyContinue |
  ForEach-Object {
    try { Remove-Item $_.FullName -Force -ErrorAction Stop; "OK : $($_.FullName)" }
    catch { "REFUS : $($_.FullName)" }   # REFUS = fichier occupé / antivirus / droits
  }
```

**(b) Les caches ne sont pas là où on purge** — deux redirections sont à
vérifier ; une valeur non vide fait chercher les verrous au mauvais endroit :

```powershell
"GRADLE_USER_HOME = [$env:GRADLE_USER_HOME]"
"PUB_CACHE = [$env:PUB_CACHE]"
```

De même, le cache pub Windows a DEUX emplacements possibles — le
`%LOCALAPPDATA%` (par défaut aujourd'hui) et l'ancien `%APPDATA%`. Purger
les `.gradle` des plugins pub aux deux :

```powershell
"$env:LOCALAPPDATA\Pub\Cache\hosted","$env:APPDATA\Pub\Cache\hosted" | ForEach-Object {
  Get-ChildItem $_ -Recurse -Directory -Filter ".gradle" -ErrorAction SilentlyContinue |
    ForEach-Object {
      try { Remove-Item $_.FullName -Recurse -Force -ErrorAction Stop; "OK : $($_.FullName)" }
      catch { "REFUS : $($_.FullName)" }
    }
}
```

**(c) Le cache lui-même est irrécupérable** (secteur disque faillible,
antivirus qui réinjecte du contenu, droits dégradés). Test décisif sans rien
détruire : pointer Gradle vers un répertoire utilisateur NEUF — variable de
session uniquement, la machine n'est pas modifiée. Gradle y re-télécharge
distribution (~140 Mo via le miroir Tencent) et dépendances : prévoir 10 à
20 minutes.

```powershell
taskkill /F /IM java.exe -ErrorAction SilentlyContinue
$env:GRADLE_USER_HOME = "C:\Users\<user>\.gradle-neuf"   # session courante seulement
cd C:\Users\<user>\AndroidStudioProjects\Academia-Helm\apps\mobile_flutter
flutter clean
flutter build apk --release
```

Interprétation :
- Build RÉUSSI → l'ancien cache était la cause : fermer toutes les consoles,
  **supprimer l'ancien cache** (`Remove-Item -Recurse -Force
  "$env:USERPROFILE\.gradle\caches"`), ouvrir une console NEUVE sans la
  variable `$env:GRADLE_USER_HOME` (sinon le build reste sur `.gradle-neuf`),
  puis relancer `flutter build apk --release` sur le cache re-téléchargé.
- Même échec sous `.gradle-neuf` → le problème n'est PAS le cache : couper
  temporairement l'antivirus tiers (Defender en exclusions : dossiers
  `AndroidStudioProjects` + `.gradle`), redémarrer Windows, et si l'erreur
  persiste encore, envoyer le journal de
  `.\gradlew.bat assembleRelease --stacktrace` (depuis `apps\mobile_flutter\android`).

### Cas 4 — « Could not initialize native services / Could not extract native JNI library » (bibliothèque JNI non extraite)

Échec quasi immédiat (~2 s), avant même la configuration des projets :

```
Gradle could not start your build.
> Could not initialize native services.
   > Could not extract native JNI library.
```

Cause : le répertoire où Gradle décompresse sa bibliothèque JNI
(`$GRADLE_USER_HOME\native\<version>\`) contient une extraction interrompue
(fichier tronqué après Ctrl+C ou coupure pendant un premier démarrage,
disque plein, antivirus) et chaque démarrage suivant échoue sur ce résidu.
Ce répertoire est un simple cache : il peut être supprimé sans condition,
Gradle le reconstruit au prochain lancement.

Procédure (PowerShell) :

```powershell
# 1. Tuer les JVM restants
taskkill /F /IM java.exe -ErrorAction SilentlyContinue

# 2. Supprimer l'extraction native corrompue — emplacement standard ET
#    .gradle-neuf si l'essai « Cas 3-bis (c) » a été fait dans cette session
Remove-Item -Recurse -Force "$env:USERPROFILE\.gradle\native" -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force "C:\Users\<user>\.gradle-neuf\native" -ErrorAction SilentlyContinue

# 3. Contrôler l'espace disque (une extraction échoue sur un disque plein)
Get-PSDrive C | Select-Object Used,Free

# 4. Reconstruire UNE seule fois
cd C:\Users\<user>\AndroidStudioProjects\Academia-Helm\apps\mobile_flutter
flutter clean
flutter build apk --release
```

À retenir :
- `$env:GRADLE_USER_HOME` n'existe que dans la session PowerShell où il a
  été posé : ouvrir une NOUVELLE fenêtre PowerShell suffit à retrouver le
  cache standard `%USERPROFILE%\.gradle` (et supprime la variable).
- Ce Cas 4 et le verrou « Unexpected lock protocol » du Cas 3 sont les deux
  visages d'un même contexte — des builds interrompus brutalement. Ne pas
  tuer java.exe pendant un build en cours ; arrêter proprement via
  `cd android ; .\gradlew.bat --stop`.

#### Cas 4-bis — la suppression de `native` n'a rien changé

Le fichier en cause est précisément
`$USERPROFILE\.gradle\native\<version>\windows-amd64\native-platform.dll.lock`
(Gradle issue #11746 : un verrou 0 octet empêche l'extraction du DLL —
même famille que le Cas 3). Si l'étape 2 du Cas 4 n'a pas suffi, exécuter
LE BLOC ENTIER d'un coup (chaque ligne est nécessaire) :

```powershell
# A. Arrêter les JVM
taskkill /F /IM java.exe 2>$null

# B. État des lieux — À RENVOYER en cas de nouvel échec
"GRADLE_USER_HOME = [$env:GRADLE_USER_HOME]"
"USERPROFILE      = [$env:USERPROFILE]"
"HOMEPATH         = [$env:HOMEPATH]"
Get-PSDrive C | Select-Object Used,Free | Format-Table -AutoSize

# C. Purger native ET tous les verrous, aux deux emplacements
Remove-Item -Recurse -Force "$env:USERPROFILE\.gradle\native" -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force "C:\Users\USER\.gradle-neuf\native" -ErrorAction SilentlyContinue
Get-ChildItem "$env:USERPROFILE\.gradle" -Recurse -Filter *.lock -ErrorAction SilentlyContinue |
  Remove-Item -Force -ErrorAction SilentlyContinue

# D. Reconstruire — sans interrompre
cd C:\Users\USER\AndroidStudioProjects\Academia-Helm\apps\mobile_flutter
flutter clean
flutter build apk --release
```

Si l'échec persiste encore après ce bloc complet, trois pistes restantes
(toutes confirmées dans les issues Gradle/StackOverflow) :

**(a) Variables d'environnement aberrantes** — `USERPROFILE`, `HOME` ou
`HOMEPATH` contenant un caractère spécial (espace, accent), un chemin de
domaine d'entreprise ou un pointeur non inscriptible font échouer l'extraction
silencieusement. Le bloc B ci-dessus les affiche ; toute valeur suspecte se
contourne en posant explicitement un home Gradle neuf, simple et inscriptible :

```powershell
$env:GRADLE_USER_HOME = "C:\gradle-home"   # session courante uniquement
mkdir C:\gradle-home -Force
flutter build apk --release   # re-télécharge distribution (~140 Mo) + deps, 10-20 min
```

Build réussi là → l'ancien `.gradle` (ou une variable) était en cause ;
supprimer l'ancien cache et conserver cette variable dans le profil
PowerShell, ou continuer avec `C:\gradle-home` comme home permanent.

**(b) Antivirus qui met en quarantaine le DLL** — consulter la quarantaine
de Defender / de l'antivirus tiers ; ajouter en exclusions
`AndroidStudioProjects`, `.gradle` (et `C:\gradle-home` si utilisé).

**(c) Java 32 bits** — un JVM 32 bits sur Windows 64 bits échoue à extraire
le DLL amd64 : vérifier avec `java -version` (la ligne doit dire
`64-Bit Server VM`) et corriger `JAVA_HOME`.

Diagnostic final infaillible — capturer la vraie exception sous le message
générique et l'envoyer :

```powershell
cd C:\Users\USER\AndroidStudioProjects\Academia-Helm\apps\mobile_flutter\android
.\gradlew.bat assembleRelease --stacktrace *> C:\Users\USER\gradle-stacktrace.txt
Select-String -Path C:\Users\USER\gradle-stacktrace.txt -Pattern "Caused by" -Context 0,2 |
  Select-Object -First 15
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
