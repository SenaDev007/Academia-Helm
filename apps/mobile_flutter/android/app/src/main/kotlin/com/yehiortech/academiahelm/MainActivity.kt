package com.yehiortech.academiahelm

import android.content.Intent
import android.content.ContentValues
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * ⭐ 2026-12-10 — Pont DEEP LINK « Continuer avec Google » (portail École).
 *
 * Flow : l'app ouvre le navigateur système sur l'URL Google OAuth renvoyée
 * par /api/school-auth/google/init (web BFF). Après le consentement, le
 * callback web redirige (302) vers `academiahelm://google-callback?...` ;
 * Android relance ici l'activité (launchMode=singleTask → la MÊME instance
 * reçoit onNewIntent, jamais de seconde instance) et le canal EventChannel
 * `app/deeplink` transmet l'URL complète à Flutter :
 *   – démarrage à froid : intent de onCreate → bufferisé dans
 *     pendingDeeplink jusqu'à l'écoute Flutter (onListen) ;
 *   – app vivante : onNewIntent → émission immédiate sur le sink.
 *
 * ⭐ 2026-12-12 — Canal `app/storage` : TÉLÉCHARGEMENT NATIF. Le bouton
 * « Télécharger » des reçus PDF/exports doit écrire le fichier dans le
 * dossier Téléchargements PUBLIC du téléphone (visible dans l'explorateur
 * de fichiers), comme un navigateur web :
 *   – API 29+ : MediaStore.Downloads (aucune permission requise) ;
 *   – API ≤ 28 : écriture directe dans Environment.DIRECTORY_DOWNLOADS
 *     après demande de WRITE_EXTERNAL_STORAGE (maxSdkVersion 28).
 * ⭐ 2026-12-19 — FlutterActivity → FlutterFragmentActivity : la connexion
 * biométrique (local_auth / empreinte digitale + reconnaissance faciale)
 * repose sur le BiometricPrompt d'AndroidX, une API FRAGMENT — elle exige
 * une FragmentActivity (FlutterFragmentActivity en est une). Les canaux
 * deeplink/storage et le cycle de vie restent strictement identiques.
 */
class MainActivity : FlutterFragmentActivity() {

    companion object {
        const val CHANNEL = "app/deeplink"
        const val STORAGE_CHANNEL = "app/storage"
        const val SCHEME = "academiahelm://"
        const val REQ_WRITE_STORAGE = 4242
    }

    private var deeplinkSink: EventChannel.EventSink? = null
    private var pendingDeeplink: String? = null

    /** Réponse différée du canal storage pendant la demande de permission. */
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveArgs: Map<*, *>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    deeplinkSink = events
                    // Deep link reçu pendant le démarrage (cold start) —
                    // Flutter vient de s'abonner : on lui transmet maintenant.
                    pendingDeeplink?.let { url ->
                        events?.success(url)
                        pendingDeeplink = null
                    }
                }

                override fun onCancel(arguments: Any?) {
                    deeplinkSink = null
                }
            })
        // Cold start : l'intent qui a lancé l'activité porte peut-être le
        // deep link (consentement Google terminé avant l'ouverture complète).
        intent?.dataString?.let { url ->
            if (url.startsWith(SCHEME)) pendingDeeplink = url
        }

        // ── Canal stockage : enregistrement dans « Téléchargements » ──
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STORAGE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDownloads" -> {
                        val args = call.arguments as? Map<*, *>
                        val bytes = args?.get("bytes") as? ByteArray
                        val fileName = args?.get("fileName") as? String
                        if (bytes == null || fileName.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "bytes/fileName requis", null)
                            return@setMethodCallHandler
                        }
                        // Android ≤ 9 : permission WRITE_EXTERNAL_STORAGE requise.
                        if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.P &&
                            ContextCompat.checkSelfPermission(
                                this, android.Manifest.permission.WRITE_EXTERNAL_STORAGE
                            ) != PackageManager.PERMISSION_GRANTED
                        ) {
                            pendingSaveResult = result
                            pendingSaveArgs = args
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE),
                                REQ_WRITE_STORAGE
                            )
                            return@setMethodCallHandler
                        }
                        val path = saveToDownloads(bytes, fileName)
                        if (path != null) result.success(path)
                        else result.error("SAVE_FAILED", "Écriture impossible", null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Écrit [fileName] dans Téléchargements public ; retourne le chemin/URI.
     *  ⭐ 2026-12-13 — durcissement : nom de fichier nettoyé (séparateurs /
     *  caractères illégaux qui faisaient échouer l'insert MediaStore),
     *  pattern IS_PENDING conforme (écriture puis publication), et erreurs
     *  explicites au lieu d'échecs silencieux. */
    private fun saveToDownloads(bytes: ByteArray, fileName: String): String? {
        return try {
            val safeName = fileName
                .replace("/", "_")
                .replace("\\", "_")
                .replace(Regex("[<>:\"|?*\\u0000-\\u001f]"), "")
                .trim()
                .ifBlank { "fichier_export" }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                    put(MediaStore.MediaColumns.MIME_TYPE, mimeFromName(safeName))
                    put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val resolver = applicationContext.contentResolver
                val uri: Uri =
                    resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                        ?: return null
                val ok = resolver.openOutputStream(uri)?.use { out ->
                    out.write(bytes)
                    out.flush()
                    true
                } ?: false
                if (!ok) {
                    resolver.delete(uri, null, null)
                    return null
                }
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                uri.toString()
            } else {
                @Suppress("DEPRECATION")
                val dir = Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_DOWNLOADS
                )
                dir.mkdirs()
                val base = File(safeName)
                var target = File(dir, safeName)
                var i = 1
                while (target.exists()) {
                    target = File(
                        dir,
                        base.nameWithoutExtension + "($i)." + base.extension
                    )
                    i++
                }
                target.writeBytes(bytes)
                target.absolutePath
            }
        } catch (e: Exception) {
            null
        }
    }

    private fun mimeFromName(name: String): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        return when (ext) {
            "pdf" -> "application/pdf"
            "xlsx" -> "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            "xls" -> "application/vnd.ms-excel"
            "csv" -> "text/csv"
            "zip" -> "application/zip"
            "png" -> "image/png"
            "jpg", "jpeg" -> "image/jpeg"
            else -> "application/octet-stream"
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_WRITE_STORAGE) {
            val result = pendingSaveResult
            pendingSaveResult = null
            if (result == null) return
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            val args = pendingSaveArgs
            pendingSaveArgs = null
            if (granted && args != null) {
                val path = saveToDownloads(
                    args["bytes"] as ByteArray,
                    args["fileName"] as String
                )
                if (path != null) result.success(path)
                else result.error("SAVE_FAILED", "Écriture impossible", null)
            } else {
                result.error("PERMISSION_DENIED", "Stockage refusé", null)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val url = intent.dataString ?: return
        if (!url.startsWith(SCHEME)) return
        val sink = deeplinkSink
        if (sink != null) {
            sink.success(url)
        } else {
            // Flutter pas encore prêt (démarrage très rapide) → bufferisé.
            pendingDeeplink = url
        }
    }
}
