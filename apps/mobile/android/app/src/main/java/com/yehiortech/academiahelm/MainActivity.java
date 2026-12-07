package com.yehiortech.academiahelm;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.WebView;
import android.widget.ImageView;

import com.getcapacitor.BridgeActivity;

/**
 * Coquille native Academia Helm.
 *
 * Anti « page blanche » (correctif du 2026-10-19) + anti « boucles de
 * loading » (correctif du 2026-12-08 — retour promoteur mobile) :
 *
 *  1. Fond du WebView NAVY (#0B2F73) — le WebView Android est BLANC par
 *     défaut ; plus aucun blanc pendant les chargements et redirections
 *     (login BFF, reprise de session, retours de paiement…).
 *
 *  2. Écran de chargement NATIF « logo + spinner »
 *     (res/layout/loading_overlay.xml) posé au-dessus du WebView dès le
 *     premier frame : il couvre UNIQUEMENT le démarrage à froid et se
 *     retire dès que la page distante (Vercel) est peinte.
 *     ⭐ 2026-12-08 — l'overlay ne se ré-affiche PLUS à chaque navigation
 *     complète : le WebView conserve l'affichage de la page courante
 *     jusqu'à ce que la suivante soit prête (comportement navigateur,
 *     identique à la version web de bureau). Avant : chaque saut de la
 *     chaîne /portal → école → /login → /app ré-affichait l'overlay
 *     plein écran (progress < 100) → l'utilisateur ne voyait QUE des
 *     boucles de loading, au démarrage comme après connexion ou à
 *     l'entrée dans l'application.
 *
 *     Couplé à capacitor.config.ts : launchShowDuration = 0 → plus de
 *     plancher artificiel de 4 s ; la splash système cède la place à cet
 *     overlay dès le premier frame dessiné, l'attente visible correspond
 *     exactement au temps de chargement réel.
 *
 *  3. ⭐ REPRISE DIRECTE (2026-12-08) — si le web a mémorisé l'hôte de
 *     l'école connectée (SchoolBrandingStore.setResumeHost, écrit par le
 *     plugin SchoolBranding depuis /app), le démarrage à froid charge
 *     DIRECTEMENT https://{ecole}.academiahelm.com/ (page institutionnelle
 *     — retour promoteur nov. 2026) au lieu de /portal : plus une seule
 *     étape intermédiaire, une seule attente de chargement.
 */
public class MainActivity extends BridgeActivity {

    /** Durée max d'affichage de l'overlay au DÉMARRAGE À FROID (garde-fou réseau mort). */
    private static final long LOADING_TIMEOUT_MS = 25_000L;

    /** Intervalle de surveillance de la progression du WebView. */
    private static final long POLL_INTERVAL_MS = 150L;

    /** Padding (dp) autour du logo école affiché dans l'overlay de chargement. */
    private static final int OVERLAY_LOGO_PADDING_DP = 64;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private View loadingOverlay;
    private long overlayShownSince = 0L;

    /** ⭐ 2026-12-08 — l'overlay ne couvre que le démarrage à froid ; dès la
     *  première page peinte (ou le garde-fou de temporisation), il est retiré
     *  DÉFINITIVEMENT pour la session : les navigations suivantes adoptent le
     *  comportement navigateur (la page courante reste affichée, comme la
     *  version web). */
    private boolean coldStartOverlayActive = true;

    /**
     * Surveille le WebView : cache l'overlay quand la PREMIÈRE page (démarrage
     * à froid) est peinte (progression 100 % + contenu rendu), puis arrête la
     * surveillance — plus JAMAIS de ré-affichage plein écran sur les
     * navigations suivantes (login, reprise de session, retour de paiement,
     * changement de portail) : le WebView garde l'ancienne page peinte, exact
     * comme un navigateur web.
     */
    private final Runnable watchLoading = new Runnable() {
        @Override
        public void run() {
            if (loadingOverlay == null) {
                // Activité détruite : ne rien planter, ne rien replanifier.
                return;
            }
            if (coldStartOverlayActive) {
                WebView webView = (getBridge() != null) ? getBridge().getWebView() : null;
                if (webView != null) {
                    boolean painted =
                        webView.getProgress() >= 100
                        && webView.getContentHeight() > 0
                        && webView.getUrl() != null;
                    boolean timedOut =
                        System.currentTimeMillis() - overlayShownSince > LOADING_TIMEOUT_MS;
                    if (painted || timedOut) {
                        loadingOverlay.setVisibility(View.GONE);
                        coldStartOverlayActive = false;
                        return; // surveillance terminée — plus rien à surveiller
                    }
                }
                handler.postDelayed(this, POLL_INTERVAL_MS);
            }
            // coldStartOverlayActive == false → boucle terminée, aucun
            // re-affichage : les navigations suivantes sont transparentes.
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        // 0) Plugin « SchoolBranding » : pont web → natif pour le widget et
        //    l'écran de chargement (voir SchoolBrandingPlugin).
        registerPlugin(SchoolBrandingPlugin.class);

        // 1) Fond navy du WebView — élimine tout fond blanc résiduel.
        WebView webView = (getBridge() != null) ? getBridge().getWebView() : null;
        if (webView != null) {
            webView.setBackgroundColor(0xFF0B2F73); // navy officiel Academia Helm
        }

        // 2) Écran de chargement natif au-dessus du contenu — visible dès le
        //    premier frame, AVANT tout dessin du contenu web distant.
        ViewGroup content = (ViewGroup) findViewById(android.R.id.content);
        loadingOverlay = getLayoutInflater().inflate(R.layout.loading_overlay, content, false);
        content.addView(loadingOverlay);
        overlayShownSince = System.currentTimeMillis();

        // 2-bis) Branding école : si l'utilisateur a déjà connecté une école,
        //    l'overlay de chargement affiche SON logo et SA couleur dès le
        //    démarrage à froid (avant même que le WebView ne peigne la page).
        applySchoolBrandingToLoadingOverlay(loadingOverlay);

        // 3) ⭐ REPRISE DIRECTE — l'hôte de l'école connectée est mémorisé par
        //    le web (plugin SchoolBranding.setResumeHost) : charger directement
        //    sa page institutionnelle au lieu de /portal. La loadUrl ci-dessous
        //    REMPLACE la navigation vers server.url déjà lancée par le Bridge
        //    (dernière loadUrl gagnante) — zéro étape intermédiaire, zéro
        //    boucle de loading. Sans hôte mémorisé (première utilisation,
        //    après logout) : /portal inchangé.
        String resumeHost = SchoolBrandingStore.getResumeHost(this);
        if (resumeHost != null && !resumeHost.trim().isEmpty()) {
            WebView webViewForResume = (getBridge() != null) ? getBridge().getWebView() : null;
            if (webViewForResume != null) {
                webViewForResume.loadUrl("https://" + resumeHost.trim() + "/");
            }
        }

        handler.postDelayed(watchLoading, POLL_INTERVAL_MS);
    }

    /**
     * Rebrande l'overlay de chargement avec l'école enregistrée dans
     * SchoolBrandingStore (widget « Branding de l'école ») : logo téléchargé
     * centré sur fond couleur école. Sans branding → splash Academia Helm
     * inchangée. Toute erreur est silencieuse : l'overlay doit JAMAIS
     * empêcher l'affichage de l'app.
     */
    private void applySchoolBrandingToLoadingOverlay(View overlay) {
        try {
            if (!SchoolBrandingStore.hasSchool(this)) {
                return;
            }

            View root = overlay.findViewById(R.id.loading_root);
            if (root != null) {
                root.setBackgroundColor(
                        SchoolBrandingStore.parsePrimaryColor(this, SchoolBrandingStore.DEFAULT_PRIMARY));
            }

            java.io.File logo = SchoolBrandingStore.logoFile(this);
            ImageView logoView = overlay.findViewById(R.id.loading_logo);
            if (logo.exists() && logo.length() > 0 && logoView != null) {
                Bitmap bitmap = BitmapFactory.decodeFile(logo.getAbsolutePath());
                if (bitmap != null) {
                    // Logo centré sur fond couleur école (remplace la splash
                    // pleine page, dont les proportions ne conviennent pas
                    // à un logo école quelconque).
                    int pad = (int) (OVERLAY_LOGO_PADDING_DP
                            * getResources().getDisplayMetrics().density);
                    logoView.setScaleType(ImageView.ScaleType.FIT_CENTER);
                    logoView.setPadding(pad, pad, pad, pad);
                    logoView.setImageBitmap(bitmap);
                }
            }
        } catch (Exception e) {
            // Le branding est cosmétique : ne JAMAIS casser le démarrage.
            android.util.Log.w("SchoolBranding", "Overlay : branding école non appliqué", e);
        }
    }

    @Override
    public void onDestroy() {
        handler.removeCallbacks(watchLoading);
        super.onDestroy();
    }
}
