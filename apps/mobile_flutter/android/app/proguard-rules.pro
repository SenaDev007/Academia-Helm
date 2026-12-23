# ═══════════════════════════════════════════════════════════════════════════
# Academia Helm — règles R8/ProGuard release (actif depuis build 1.0.120+128)
#
# Contexte : Play Console « Optimisation du code DEX inférieure au seuil »
# (Obscurcissement 1 % < seuil 25 %, échéance févr. 2027). Cause : R8
# désactivé (minifyEnabled false par défaut chez Flutter). Réactivé dans
# app/build.gradle (minifyEnabled + shrinkResources + proguardFiles).
#
# Ce fichier contient UNIQUEMENT les règles nécessaires au-delà des règles
# consommateurs embarquées par les librairies (AndroidX, plugins Flutter) :
#   • le plugin Gradle Flutter injecte AUTOMATIQUEMENT ses règles
#     (flutter_proguard_rules.pro) quand minifyEnabled=true — les règles
#     io.flutter ci-dessous sont un doublon VOLONTAIREMENT conservé :
#     idempotent, il garantit le pont même si le plugin change de mécanisme ;
#   • androidx.core, androidx.biometric (local_auth), androidx.security
#     (flutter_secure_storage), Play Core (in_app_update), sqflite, etc.
#     fournissent leurs consumer rules dans leurs AAR.
# ═══════════════════════════════════════════════════════════════════════════

# ── Flutter : embedding + pont plugin ↔ moteur ─────────────────────────────
# Le moteur Flutter natif (libflutter.so) accède à ces classes Java/Kotlin par
# JNI avec des noms EXACTS : ne JAMAIS les laisser obfusquer.
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }

# ── Pont natif maison : MainActivity (canaux app/deeplink, app/storage) ────
# FlutterFragmentActivity + MethodChannel/EventChannel ; AGP génère déjà une
# keep rule via le manifest, celle-ci sécurise les overrides de
# configureFlutterEngine / onNewIntent / onRequestPermissionsResult.
-keep class com.yehiortech.academiahelm.MainActivity { *; }

# ── In-App Updates (Google Play Core) ──────────────────────────────────────
# in_app_update → com.google.android.play.core : historiquement chargé par
# réflexion (Play Core 1.x). Les Play Core 2.x embarquent leurs consumer
# rules — ce keep est le filet de sécurité qui évite tout crash du canal
# « mise à jour silencieuse » si la résolution retombe sur une ancienne
# version de la librairie. -dontwarn correspondant requis par certains
# classpath Play Core.
-keep class com.google.android.play.core.** { *; }
-dontwarn com.google.android.play.core.**

# ── Erreurs R8 « Missing class » ───────────────────────────────────────────
# Si un build échoue avec « Missing class com.example.Foo » (référence
# spéculative d'une librairie, jamais appelée à l'exécution), ajouter ici :
#   -dontwarn com.example.Foo
# puis relancer le build — cf. README-BUILD.md § R8 & obfuscation DEX.
