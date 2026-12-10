package com.yehiortech.academiahelm

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel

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
 */
class MainActivity : FlutterActivity() {

    companion object {
        const val CHANNEL = "app/deeplink"
        const val SCHEME = "academiahelm://"
    }

    private var deeplinkSink: EventChannel.EventSink? = null
    private var pendingDeeplink: String? = null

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
