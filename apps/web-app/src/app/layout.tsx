/**
 * Root Layout
 * 
 * Layout global de l'application Next.js
 * 
 * ⚠️ NEXT.JS = WEB UNIQUEMENT
 * Aucune dépendance Electron ou Desktop
 */

import type { Metadata, Viewport } from 'next';
import localFont from 'next/font/local';
import Script from 'next/script';
import './globals.css';
// ⭐ FEDERIS — Design system WinAgro-inspired (palette navy/or conservée)
import '@/styles/federis.css';
// ⭐ REFONTE LANDING 2026-12 — design system du site public (Sora/Inter,
// sections alternées, lp-*). Importé au layout car le header (header-1) et
// le footer (footer-2) — partagés par toutes les pages publiques —
// utilisent aussi ces classes.
import '@/styles/landing-refonte.css';
// ⭐ OFFLINE-FIRST RÉACTIVÉ (sept. 2026) — SW universel + cleanup des anciens SW
import { ServiceWorkerCleanup } from '@/components/pwa/ServiceWorkerCleanup';
import { UniversalSWRegister } from '@/components/pwa/UniversalSWRegister';
// ⭐ T57 (2026-10-01) — guérisseur de SW périmé : le portail patronat national
//    affichait « Impossible de charger » sur tous les modules à cause d'un SW
//    contrôleur resté sur une ancienne version (déploiements sans bump sw.js).
//    Ce garde compare contrôleur ↔ /sw.js servi et force la mise à jour
//    (reload unique) — couvre TOUS les portails (patronat, école, Helm, public).
import { SWVersionGuard } from '@/components/pwa/SWVersionGuard';
// ⭐ v3.2.0 — navigation complète hors ligne (fini le spinner au changement de module)
import { OfflineNavigation } from '@/components/pwa/OfflineNavigation';
// OrionWidget — désactivé temporairement, sera réimplémenté selon les specs
// import OrionWidget from '@/components/OrionWidget';
import { BRAND } from '@/lib/brand';
import {
  buildSiteVerification,
  getPublicSiteUrl,
  OG_IMAGE_MAIN,
  OG_IMAGE_TENANT,
  buildAbsoluteOGImageUrl,
  detectRequestHostname,
  isMainDomain,
} from '@/lib/seo';
import { buildHreflangLanguages } from '@/lib/seo/locales';
import { cn } from "@/lib/utils";
import { ToastContainer } from '@/components/ui/toast';
import I18nWrapper from '@/components/i18n/I18nWrapper';
import { PWARegister } from '@/components/pwa/PWARegister';
import { extractSchoolSubdomain } from '@/lib/pwa/manifest-branding';

// ✅ POLICES LOCALES - Téléchargées depuis Google Fonts et stockées localement
// 
// Avantages :
// - Pas de dépendance à la connexion Internet
// - Chargement plus rapide (pas de requête externe)
// - Fonctionne même si Google Fonts est inaccessible
// - Meilleure performance et contrôle
// 
// Les fichiers de police sont stockés dans : src/fonts/inter/
// ✅ POLICES LOCALES — 4 graisses en WOFF2 (subset Latin) — 79 KB total (vs 1.27 MB en TTF)
// Conversion TTF → WOFF2 + subset Latin de base : 94% de réduction.
// Si une page a besoin de plus de glyphs (Cyrillique, Grec, etc.), ajouter
// un font-face dynamique ou remettre les TTF originaux (backup dans _originals-ttf/).
const inter = localFont({
  src: [
    {
      path: '../fonts/inter/inter-400.woff2',
      weight: '400',
      style: 'normal',
    },
    {
      path: '../fonts/inter/inter-500.woff2',
      weight: '500',
      style: 'normal',
    },
    {
      path: '../fonts/inter/inter-600.woff2',
      weight: '600',
      style: 'normal',
    },
    {
      path: '../fonts/inter/inter-700.woff2',
      weight: '700',
      style: 'normal',
    },
  ],
  display: 'swap', // ✅ Afficher le texte immédiatement avec fallback
  fallback: ['system-ui', '-apple-system', 'BlinkMacSystemFont', 'Segoe UI', 'Roboto', 'sans-serif'], // ✅ Fallback système
  variable: '--font-sans', // Aligné Shadcn / design system (--font-sans)
  preload: true, // ✅ Précharger les polices locales (rapide, pas de timeout)
});

// ✅ SORA — police display du site public (refonte landing 2026-12) :
// titres section / cartes / marquee. Hébergée localement (subset latin,
// 3 graisses ≈ 45 KB) — aucune dépendance réseau. Repli sur Inter.
const sora = localFont({
  src: [
    {
      path: '../fonts/sora/sora-400.woff2',
      weight: '400',
      style: 'normal',
    },
    {
      path: '../fonts/sora/sora-600.woff2',
      weight: '600',
      style: 'normal',
    },
    {
      path: '../fonts/sora/sora-700.woff2',
      weight: '700',
      style: 'normal',
    },
  ],
  display: 'swap',
  fallback: ['var(--font-sans)', 'system-ui', 'sans-serif'],
  variable: '--font-display',
  preload: true,
});

// Titre / description SEO (landing publique — domaine principal)
const defaultTitle = 'Academia Helm — Logiciel de gestion scolaire en Afrique';
const defaultDescription =
  'Pilotez votre école privée avec Academia Helm : gestion des élèves, finances, examens, RH et IA de direction ORION.';

const siteUrl = getPublicSiteUrl();
const verification = buildSiteVerification();

/**
 * generateMetadata — détection dynamique du domaine pour l'image Open Graph.
 *
 * - Domaine principal (academiahelm.com, www.academiahelm.com)
 *   → /images/OpenGraph-AcademiaHelm.webp
 *
 * - Sous-domaine tenant (*.academiahelm.com)
 *   → /images/OpenGraph-AcademiaHelmTenants.webp
 *
 * Les URLs des images OG sont absolues (requis par les crawlers :
 * Facebook, WhatsApp, Twitter/X, LinkedIn, Telegram, etc.).
 */
export async function generateMetadata(): Promise<Metadata> {
  const hostname = await detectRequestHostname();
  const mainDomain = isMainDomain(hostname);
  const ogImageAbsolute = buildAbsoluteOGImageUrl(hostname);

  // Ajuster titre/description pour les sous-domaines tenant
  const tenantSubdomain = mainDomain
    ? null
    : hostname.split(':')[0].split('.')[0];

  // ⭐ PWA — manifest et icône iOS dynamiques selon le contexte :
  //   - Domaine principal → /manifest.json (site corporate Academia Helm,
  //     branding AH, icône statique)
  //   - Sous-domaine école → /manifest-site.webmanifest (branding de
  //     l'école : nom, logo, couleurs — résolu côté route). L'icône iOS
  //     (apple-touch-icon) est générée à la volée par /pwa-icon à partir
  //     du logo de l'école.
  //   Les pages de l'application (/app/*, /login, /portal) surchargent ce
  //   manifest par /manifest-app.webmanifest (voir leurs layouts).
  const schoolSubdomain = mainDomain ? null : extractSchoolSubdomain(hostname.split(':')[0]);
  const manifestUrl = schoolSubdomain ? '/manifest-site.webmanifest' : '/manifest.json';
  const appleTouchIcon = schoolSubdomain
    ? `/pwa-icon?tenant=${encodeURIComponent(schoolSubdomain)}&s=180`
    : '/apple-touch-icon.png';

  const title = mainDomain
    ? defaultTitle
    : `${tenantSubdomain} — Portail Academia Helm`;

  const description = mainDomain
    ? defaultDescription
    : `Accédez au portail de votre établissement sur Academia Helm. Gestion scolaire, notes, emplois du temps et plus.`;

  const url = mainDomain
    ? 'https://www.academiahelm.com'
    : `https://${hostname.split(':')[0]}`;

  // Type MIME : JPG pour image statique, PNG pour image dynamique tenant
  const ogImageType = mainDomain ? 'image/jpeg' : 'image/png';

  return {
    metadataBase: new URL('https://www.academiahelm.com'),
    title,
    description,
    keywords: [
      'pilotage éducatif',
      'plateforme éducation',
      'gestion établissement scolaire',
      'logiciel école',
      'ORION IA',
      BRAND.name,
      'Bénin',
      "Afrique de l'Ouest",
    ],
    authors: [{ name: BRAND.name, url: siteUrl }],
    creator: 'YEHI OR Tech',
    publisher: BRAND.name,
    category: 'technology',
    ...(verification ? { verification } : {}),
    appleWebApp: {
      capable: true,
      statusBarStyle: 'default',
      title: mainDomain ? 'Academia Helm' : `${tenantSubdomain} — Academia Helm`,
    },
    icons: {
      icon: [
        { url: '/favicon.ico', sizes: 'any' },
        { url: '/icon.png', type: 'image/png' },
      ],
      apple: [{ url: appleTouchIcon }],
      shortcut: '/favicon.ico',
    },
    manifest: manifestUrl,
    openGraph: {
      type: 'website',
      locale: 'fr_FR',
      url,
      siteName: BRAND.name,
      title,
      description,
      images: [
        {
          url: ogImageAbsolute,
          width: 1200,
          height: 630,
          alt: title,
          type: ogImageType,
        },
      ],
    },
    twitter: {
      card: 'summary_large_image',
      title,
      description,
      images: [ogImageAbsolute],
    },
    robots: {
      index: true,
      follow: true,
      googleBot: {
        index: true,
        follow: true,
        'max-video-preview': -1,
        'max-image-preview': 'large',
        'max-snippet': -1,
      },
    },
  };
}

export const viewport: Viewport = {
  width: 'device-width',
  initialScale: 1,
  viewportFit: 'cover',
  themeColor: '#0D1F6E',
};

export default function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <html lang="fr" className={cn('scroll-smooth', 'font-sans', inter.variable, sora.variable)}>
      <head>
        {/* apple-mobile-web-app-title est généré dynamiquement par
            generateMetadata (appleWebApp.title) — pas de meta statique ici
            pour éviter les doublons et garder le titre par école. */}
      </head>
      <body className={`${inter.className} antialiased overflow-x-hidden`}>
        <I18nWrapper>
          {children}
        </I18nWrapper>
        {/* ⭐ OFFLINE-FIRST RÉACTIVÉ — purge des anciens SW orphelins */}
        <ServiceWorkerCleanup />
        {/* ⭐ T57 — guérison automatique des SW périmés (contrôleur ≠ servi) */}
        <SWVersionGuard />
        <ToastContainer />

        {/* ⭐ PWA — Service Worker unifié (push + cache + installabilité
            sur PC et mobile). Captures précoces de beforeinstallprompt
            pour les bannières d'installation (PWAInstallPrompt). */}
        <PWARegister />

        {/* ⭐ RÉCUPÉRATION CHUNKS — script pré-hydratation : les échecs de
            chargement de chunks (réseau instable / déploiement récent) sont
            interceptés AVANT le montage React (sinon page blanche), avec
            garde anti-boucle (max 2 reloads / 60 s, sessionStorage partagé
            avec src/lib/chunk-recovery.ts). Logique dupliquée volontairement :
            ce script doit être inline et autonome (pas d'import de module).
            ⭐ v2 (sept. 2026) : HORS LIGNE → JAMAIS de reload immédiat (le
            réseau est coupé, recharger ne sert à rien — c'était la source
            des « rechargements brutaux répétés ») : on programme un reload
            UNIQUE au retour du réseau ('online', max 1/session onglet). */}
        <Script id="chunk-load-recovery" strategy="beforeInteractive">
          {`(function(){try{
  var KEY='ah_chunk_reload_state',WIN=60000,MAX=2,DELAY=600,scheduled=false,OK='1';
  function isMsg(m){if(!m)return false;m=(''+m).toLowerCase();
    return m.indexOf('failed to load chunk')>-1||m.indexOf('loading chunk')>-1||
      m.indexOf('loading css chunk')>-1||m.indexOf('chunkloaderror')>-1||
      m.indexOf('failed to fetch dynamically imported module')>-1||
      m.indexOf('error loading dynamically imported module')>-1||m.indexOf('importing a module script failed')>-1;}
  function read(){try{var r=JSON.parse(sessionStorage.getItem(KEY)||'null');
    return r&&typeof r.t==='number'&&typeof r.n==='number'?r:null;}catch(e){return null;}}
  function can(){var s=read();if(!s)return true;if(Date.now()-s.t>WIN)return true;return s.n<MAX;}
  function mark(){try{var p=read(),e=!p||Date.now()-p.t>WIN;
    sessionStorage.setItem(KEY,JSON.stringify({t:Date.now(),n:e?1:p.n+1}));}catch(e2){}}
  function reloadOnceOnline(){try{
    if(sessionStorage.getItem('ah_chunk_online_reload')===OK)return;
    sessionStorage.setItem('ah_chunk_online_reload',OK);}catch(e){}
    window.addEventListener('online',function(){
      setTimeout(function(){try{location.reload();}catch(e3){}},DELAY);},{once:true});}
  function recover(){if(scheduled)return;
    if(!navigator.onLine){reloadOnceOnline();return;}
    if(!can())return;scheduled=true;mark();
    setTimeout(function(){try{location.reload();}catch(e3){}},DELAY);}
  function onErr(e){
    try{
      var msg=(e&&e.message)||(e&&e.error&&e.error.message)||'';
      if(isMsg(msg))return recover();
      var t=e&&e.target,tag=t&&t.tagName;
      if(tag==='SCRIPT'||tag==='LINK'){
        var u=(t.src||t.href||'');
        if(/\\/_next\\/static\\/[^?]+\\.(js|css)/.test(u))return recover();
      }
    }catch(x){}
  }
  function onRej(e){
    try{var r=e&&e.reason, m=(r&&(r.message||(''+r)))||'';
      if(isMsg(m))recover();}catch(x){}
  }
  window.addEventListener('error',onErr,true);
  window.addEventListener('unhandledrejection',onRej);
}catch(e){}})();`}
        </Script>
        {/* ────────────────────────────────────────────────────────────────
            🚀 Partytown — exécute les scripts tiers dans un Web Worker
            ────────────────────────────────────────────────────────────────
            ⭐ PERF (chantier GTMetrix) : strategy afterInteractive au lieu de
            beforeInteractive — un script servi par un CDN tiers (jsdelivr)
            ne doit JAMAIS bloquer l'hydratation ni le LCP. GA reste en
            lazyOnload (après le load event) : Partytown se charge entre les
            deux, avant les scripts qu'il doit intercepter. Gain : plus de
            dépendance critique du 1er rendu à un CDN externe.
            ⭐ T57 (2026-10-01) — AUTO-HÉBERGÉ dans public/~partytown/ :
            chargé depuis le CDN, le bootstrap enregistrait son Service
            Worker sur /~partytown/partytown-sw.js qui N'EXISTAIT PAS sur
            nos origines (404 console à CHAQUE chargement de page — tous
            portails) et le fallback sandbox n'était jamais monté → les
            scripts type="text/partytown" (GA) ne s'exécutaient pas. Avec
            la lib locale : SW 200, sandbox fonctionnel, plus de bruit.
            La convention public/~partytown/ est celle de l'intégration
            officielle Next.js de Partytown.
            ──────────────────────────────────────────────────────────────── */}
        <Script
          src="/~partytown/partytown.js"
          strategy="afterInteractive"
        />
        {/* ✅ Google Analytics via Partytown (type="text/partytown") —
            s'exécute dans un Web Worker, ne bloque pas le main thread */}
        <Script
          src="https://www.googletagmanager.com/gtag/js?id=G-TG29Y7XL8S"
          strategy="lazyOnload"
          type="text/partytown"
        />
        <Script id="google-analytics" strategy="lazyOnload" type="text/partytown">
          {`
            window.dataLayer = window.dataLayer || [];
            function gtag(){dataLayer.push(arguments);}
            gtag('js', new Date());
            gtag('config', 'G-TG29Y7XL8S');
          `}
        </Script>
        {/* ⭐ Offline-first : enregistrer le Service Worker sur TOUTES les pages
            (site public, login, portails, app authentifiée) */}
        <UniversalSWRegister />

        {/* ⭐ v3 (sept. 2026, retour promoteur « rechargement trop brutal hors
            ligne ») : la page lit le Cache Storage (partagé avec le SW) pour
            classifier les liens AVANT tout clic — payload RSC en cache →
            AUCUNE interception (navigation SPA fluide, modules visités sans
            rechargement) ; HTML seul en cache → navigation complète servie
            par le SW ; rien → navigation SPA tentée, error boundary gracieuse
            en cas d'échec (jamais de spinner infini). */}
        <OfflineNavigation />

        {/* CrispChat déplacé vers app/layout-client.tsx — uniquement pour les pages authentifiées */}
        {/* ORION Widget — désactivé temporairement, sera réimplémenté selon les specs */}
      </body>
    </html>
  );
}
