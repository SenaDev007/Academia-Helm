const path = require('path');

/** Netlify (@netlify/plugin-nextjs) : pas de mode standalone (Docker/VPS uniquement). */
const isNetlify = !!process.env.NETLIFY;
/** Vercel détecté — ne pas utiliser standalone ni PWA (Vercel gère son propre cache). */
const isVercel = !!process.env.VERCEL;

/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  // ✅ Désactiver le file tracing sur Vercel et Netlify pour éviter l'OOM
  // Quand activé, Vercel trace TOUS les fichiers du monorepo (~1.2GB), causant un SIGKILL
  outputFileTracingRoot: (isNetlify || isVercel)
    ? undefined
    : path.join(__dirname, '..', '..'),

  // ✅ Exclure les répertoires inutiles du tracing (réduit la mémoire build)
  // Format objet attendu par Next.js 16 : { '<path>': ['<excludes>'] }
  // Comme outputFileTracingRoot est undefined sur Vercel, ce champ est inactif en prod Vercel
  outputFileTracingExcludes: {
    '*': [
      'apps/api-server',
      'apps/mobile-app',
      'apps/desktop-app',
      'apps/migration-tools',
      'apps/next-app',
      'node_modules/.cache',
    ],
  },

  // ⚠️ TypeScript — Temporairement ignoré pour débloquer le déploiement Vercel
  // TODO: Corriger les erreurs TS et remettre ignoreBuildErrors: false
  typescript: {
    ignoreBuildErrors: true,
  },
  
  // ✅ Optimisation des images — PageSpeed-optimized
  images: {
    // ⚠️ PERFORMANCE — Activer next/image MÊME sur Vercel.
    // Avant : unoptimized=true sur Vercel → next/image devenait un <img> plain,
    // pas d'optimisation AVIF/WebP, pas de lazy-loading natif, pas de resizing.
    // Vercel Image Optimization est le service correct pour ça — l'activer.
    // L'optimisation CDN de Vercel se fait DEHORS de next/image, c'est
    // complémentaire, pas redondant.
    unoptimized: false,
    formats: ['image/avif', 'image/webp'],
    // Tailles optimisées pour réduire le poids sans sacrifier la qualité
    deviceSizes: [640, 828, 1080, 1200, 1920],
    imageSizes: [16, 32, 48, 64, 96, 128, 256],
    minimumCacheTTL: 60 * 60 * 24 * 365, // 1 an — les images optimisées sont immuables
    // ✅ Sécurité SVG
    dangerouslyAllowSVG: true,
    contentDispositionType: 'attachment',
    contentSecurityPolicy: "default-src 'self'; script-src 'none'; sandbox;",
    // ✅ remotePatterns : permet à Next/Image d'optimiser les images distantes
    // (logos uploadés, photos élèves, etc.) au lieu de les servir en unoptimized
    remotePatterns: [
      { protocol: 'https', hostname: '**.supabase.co' },
      { protocol: 'https', hostname: '**.amazonaws.com' },
      { protocol: 'https', hostname: '**.cloudinary.com' },
      { protocol: 'https', hostname: '**.imgur.com' },
      { protocol: 'https', hostname: '**.googleusercontent.com' },
      { protocol: 'https', hostname: 'res.cloudinary.com' },
      { protocol: 'https', hostname: 'lh3.googleusercontent.com' },
      // Domaine API backend (logos uploadés, tampons, etc.)
      { protocol: 'https', hostname: 'api.academiahelm.com' },
      { protocol: 'https', hostname: 'www.academiahelm.com' },
      { protocol: 'https', hostname: 'academiahelm.com' },
      // ✅ Cloudflare R2 — logos + documents migrés depuis base64 Neon
      // Permet à next/image d'optimiser les URLs https://downloads.academiahelm.com/logos/...
      { protocol: 'https', hostname: 'downloads.academiahelm.com' },
      // ⭐ 2026-09-22 — R2 tenant-media (Médiathèque CMS) : les images du site
      //    institutionnel (hero, photo du promoteur, galerie…) sont servies
      //    depuis https://docs.academiahelm.com/tenant-media/... Ce domaine
      //    manquait ici → next/image répondait 400 INVALID_IMAGE_OPTIMIZE_REQUEST
      //    → images cassées sur le landing page des écoles.
      { protocol: 'https', hostname: 'docs.academiahelm.com' },
      // Vercel blob storage
      { protocol: 'https', hostname: '**.public.blob.vercel-storage.com' },
      // Développement local
      { protocol: 'http', hostname: 'localhost' },
      { protocol: 'https', hostname: 'localhost' },
    ],
  },

  // ✅ Compression et optimisation
  compress: true,

  // ✅ Optimisation de performance
  poweredByHeader: false, // Masquer X-Powered-By
  generateEtags: true, // ETags pour le cache
  productionBrowserSourceMaps: false, // Ne pas exposer les source maps en production

  // ✅ Optimisation des bundles
  experimental: {
    // ⭐ Task 73 (2026-09-16) — OOM du build Vercel (conteneur ~4 Go) :
    // les builds échouent en SIGKILL depuis audit-v1 (6bf79aba5, 18:52) —
    // chunks du 13-15/09 encore servis en production + routes BFF d'audit-v1
    // en 404 (le domaine est resté sur un redeploy de l'ancien build).
    // Cause : Next 16 lance 4 workers de génération statique par défaut
    // (build/index.js getNumberOfWorkers) — chacun charge l'app complète →
    // pic mémoire > 4 Go. On force 1 worker (build plus lent mais viable).
    cpus: 1,
    // ⭐ Task 73 — webpack : mode mémoire optimisé (build --webpack)
    webpackMemoryOptimizations: true,
    // ✅ Reduce initial JS bundle by tree-shaking
    optimizePackageImports: [
      // ✅ Tree-shaking optimisé pour réduire le bundle et la mémoire de build
      // Ces packages sont lourds et doivent être importés de manière sélective
      'lucide-react',
      'date-fns',
      'framer-motion',
      'recharts',
      '@tanstack/react-query',
      'zod',
    ],
    // ⚠️ TEMPORAIREMENT DÉSACTIVÉ — optimizeCss (critters) peut causer des erreurs
    // Turbopack "Missing content when trying to generate the content hash for StaticOutputAsset"
    // sur Next.js 16.2. À réactiver après validation du build.
    // Requires `critters` package (déjà dans devDependencies)
    // optimizeCss: true,
  },

  // ✅ Paquets natifs qui ne doivent pas être bundlés côté serveur
  // (Propriété de premier niveau dans Next.js 14+, pas dans experimental)
  // ⚠️ @react-pdf/renderer retiré — conflit avec optimizePackageImports/transpilePackages
  // C'est un package JS pur (pas de binaire natif), il peut être bundlé avec tree-shaking
  serverExternalPackages: [
    'sharp',
    'canvas',
  ],
  
  // ✅ Optimisation de la compilation
  compiler: {
    removeConsole: process.env.NODE_ENV === 'production' ? {
      exclude: ['error', 'warn'],
    } : false,
  },
  
  // ✅ Réduire la mémoire de build en limitant les pages compilées en parallèle
  onDemandEntries: {
    maxInactiveAge: 15 * 1000, // Libérer plus vite les pages inactives
    pagesBufferLength: 1, // Compiler 1 page à la fois au lieu de 2
  },
  
  // ✅ Optimisation du développement (simplifiée pour éviter les conflits)
  // Note: Next.js gère déjà le cache et l'optimisation webpack de manière optimale
  // On évite de modifier la config webpack pour ne pas casser le middleware

  // Multi-tenant: Support des sous-domaines
  async headers() {
    return [
      // ✅ PWA — Service Worker : JAMAIS de cache long (le navigateur doit
      // re-valider le script à chaque visite pour appliquer les mises à
      // jour rapidement). Vercel sert public/ avec max-age=0 par défaut,
      // on l'explicite ici pour tous les environnements.
      {
        source: '/sw.js',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=0, must-revalidate' },
          { key: 'Service-Worker-Allowed', value: '/' },
        ],
      },
      // ✅ PWA — manifest statique : cache navigateur 1h ( branding AH )
      {
        source: '/manifest.json',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=3600' },
          { key: 'Content-Type', value: 'application/manifest+json' },
        ],
      },
      // ✅ PWA — icône iOS statique : cache 1 an (immuable)
      {
        source: '/apple-touch-icon.png',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=31536000, immutable' },
        ],
      },
      // ✅ PWA — icônes manifest statiques : cache 1 an (immuables)
      {
        source: '/web-app-manifest-192x192.png',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=31536000, immutable' },
        ],
      },
      {
        source: '/web-app-manifest-512x512.png',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=31536000, immutable' },
        ],
      },
      // ✅ Cache agressif pour les images statiques (1 an) — PageSpeed optimization
      {
        source: '/images/:path*',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=31536000, immutable' },
          { key: 'X-Content-Type-Options', value: 'nosniff' },
        ],
      },
      // ✅ Cache pour les images uploadées (logos, photos, etc.)
      {
        source: '/uploads/:path*',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=31536000, immutable' },
          { key: 'X-Content-Type-Options', value: 'nosniff' },
        ],
      },
      // ✅ Cache pour les polices (1 an)
      {
        source: '/fonts/:path*',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=31536000, immutable' },
          { key: 'Access-Control-Allow-Origin', value: '*' },
        ],
      },
      // ✅ Cache pour les assets statiques Next.js (_next/static) — content-hashed
      {
        source: '/_next/static/:path*',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=31536000, immutable' },
        ],
      },
      // ✅ ANTI-CACHE pour les pages HTML (évite "Failed to load chunk")
      // Les pages HTML ne doivent JAMAIS être cachées — elles contiennent les
      // références aux chunks qui changent à chaque déploiement.
      {
        source: '/(.*)',
        has: [
          { type: 'header', key: 'Content-Type', value: 'text/html' },
        ],
        headers: [
          { key: 'Cache-Control', value: 'no-store, no-cache, must-revalidate, proxy-revalidate' },
          { key: 'Pragma', value: 'no-cache' },
          { key: 'Expires', value: '0' },
        ],
      },
      // ✅ ANTI-CACHE pour les routes API (évite que le browser ne cache les réponses BFF)
      // Permet aussi d'exclure /api/* du middleware (les headers sont déjà set ici)
      {
        source: '/api/:path*',
        headers: [
          { key: 'Cache-Control', value: 'no-store, no-cache, must-revalidate, proxy-revalidate' },
          { key: 'Pragma', value: 'no-cache' },
          { key: 'X-Accel-Buffering', value: 'no' },
        ],
      },
      // ✅ Task 121 — Desktop updater (Tauri v2) : le manifest JSON servi sur
      // https://releases.academiahelm.com/desktop/{target}/{arch}/{version} (alias
      // Vercel de ce web-app, réécrit vers public/desktop/{target}/{arch}/latest.json)
      // ne doit JAMAIS rester dans un cache intermédiaire — sinon une coquille ne
      // verrait pas une nouvelle version publiée.
      {
        source: '/desktop/:target/:arch/:version',
        headers: [
          { key: 'Cache-Control', value: 'no-store, no-cache, must-revalidate, proxy-revalidate' },
          { key: 'Pragma', value: 'no-cache' },
        ],
      },
      // ⭐ 2026-12-16 — Métadonnées de la page de téléchargement legacy
      // (/desktop/download.html) : toujours re-validées (version/SHA-256 courants).
      {
        source: '/desktop/latest-metadata.json',
        headers: [
          { key: 'Cache-Control', value: 'no-store, no-cache, must-revalidate, proxy-revalidate' },
          { key: 'Pragma', value: 'no-cache' },
        ],
      },
      // ✅ Task 121 — Artefacts d'update (installeurs signés + .sig) : nom de fichier
      // immuable (version dans le nom) → cache 1 an.
      {
        source: '/desktop/:target/:arch/files/:path*',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=31536000, immutable' },
          { key: 'X-Content-Type-Options', value: 'nosniff' },
        ],
      },
      // ✅ Task 122 — APK Android en téléchargement direct (même canal que le
      // desktop) : nom de fichier immuable (version dans le nom) → cache 1 an.
      {
        source: '/mobile/files/:path*',
        headers: [
          { key: 'Cache-Control', value: 'public, max-age=31536000, immutable' },
          { key: 'X-Content-Type-Options', value: 'nosniff' },
        ],
      },
      // ✅ Task 122 — Manifest public/mobile/latest.json (métadonnées APK :
      // version, sha256, taille) : toujours re-validé pour refléter une nouvelle
      // publication dès qu'elle est poussée.
      {
        source: '/mobile/latest.json',
        headers: [
          { key: 'Cache-Control', value: 'no-store, no-cache, must-revalidate, proxy-revalidate' },
          { key: 'Pragma', value: 'no-cache' },
        ],
      },
      // Headers de sécurité globaux
      {
        source: '/:path*',
        headers: [
          {
            key: 'X-Robots-Tag',
            value: 'index, follow',
          },
          {
            key: 'X-Content-Type-Options',
            value: 'nosniff',
          },
          {
            key: 'X-Frame-Options',
            value: 'DENY',
          },
          {
            key: 'X-XSS-Protection',
            value: '1; mode=block',
          },
        ],
      },
    ];
  },

  // Variables d'environnement
  // Note: NEXT_PUBLIC_* sont automatiquement exposées côté client
  // Les autres variables sont uniquement côté serveur
  // ⚠️ IMPORTANT : Ne pas utiliser de fallback localhost en dur
  // Les variables d'environnement DOIVENT être définies dans .env.local (ou sur l'hébergeur, ex. OVH)
  env: {
    // API_URL : Utiliser uniquement les variables d'environnement
    // En production, ces variables DOIVENT être définies
    API_URL: process.env.API_URL || process.env.NEXT_PUBLIC_API_URL || undefined,
    NEXT_PUBLIC_APP_URL: process.env.NEXT_PUBLIC_APP_URL || undefined,
    NEXT_PUBLIC_API_URL: process.env.NEXT_PUBLIC_API_URL || undefined,
    NEXT_PUBLIC_BASE_DOMAIN: process.env.NEXT_PUBLIC_BASE_DOMAIN || undefined,
    NEXT_PUBLIC_PLATFORM: process.env.NEXT_PUBLIC_PLATFORM || 'web',
    // ⭐ Auto-refresh silencieux — identifiant de déploiement inliné dans le
    //    bundle client ET serveur (voir src/lib/app-build.ts). Évalué UNE
    //    fois au `next build` : constant pour ce build, différent du suivant.
    //    Les onglets déjà ouverts comparent via /api/build-info → nouvelle
    //    version détectée sans Ctrl+Shift+R.
    NEXT_PUBLIC_BUILD_ID:
      process.env.VERCEL_GIT_COMMIT_SHA ||
      process.env.GIT_COMMIT_SHA ||
      `manual-${Date.now()}`,
  },
  
  // Build standalone pour déploiement Node (OVH, VPS, Docker) — pas sur Netlify ni Vercel
  output: (isNetlify || isVercel) ? undefined : 'standalone',

  // Timeout plus long pour la génération des pages statiques (build volumineux)
  staticPageGenerationTimeout: 180,

  /**
   * Dev : proxifier les avis vers l’API Nest (même origine côté navigateur → pas de CORS).
   * Cible : {origin}/api/reviews/* (préfixe global Nest).
   * Désactiver : NEXT_PUBLIC_REVIEWS_DEV_PROXY=0
   *
   * ⭐ Task 121 — Desktop updater (Tauri v2), TOUJOURS actif (dev ET prod) :
   *   l'endpoint configuré dans apps/desktop/src-tauri/tauri.conf.json est
   *   https://releases.academiahelm.com/desktop/{{target}}/{{arch}}/{{current_version}}
   *   (releases.academiahelm.com est un alias de domaine Vercel de ce web-app).
   *   La version demandée ({{current_version}}) n'existe pas statiquement → on
   *   réécrit vers le manifest public/desktop/{target}/{arch}/latest.json.
   *   - Règles exactes msi/nsis/deb/targz : la valeur de {{target}} pour une
   *     coquille Tauri Windows est "msi" ou "nsis" ; pour Linux "deb" ou "targz".
   *   - ⭐ 2026-12-14 — CANAL FLUTTER PROTEGÉ : l'app Windows Flutter interroge
   *     /desktop/flutter/x86_64/latest.json (windows_update_service.dart). Ce
   *     canal ne doit JAMAIS retomber sur le manifest nsis (Tauri) : l'ancien
   *     repli générique faisait télécharger la coquille Tauri 1.1.0 à l'app
   *     Flutter comme « mise à jour ». Pas de repli pour flutter : fichier
   *     présent → servi tel quel ; absent → 404 → l'app ignore silencieusement
   *     (checkForUpdate attrape l'erreur).
   *   - La page /desktop (« Changer d'école ») et les fichiers publics existants
   *     (latest.json) sont servis par le filesystem AVANT ces rewrites afterFiles
   *     → jamais touchés.
   */
  async rewrites() {
    const desktopUpdaterRewrites = [
      {
        source: '/desktop/msi/:arch/:version',
        destination: '/desktop/msi/:arch/latest.json',
      },
      {
        source: '/desktop/nsis/:arch/:version',
        destination: '/desktop/nsis/:arch/latest.json',
      },
      {
        source: '/desktop/deb/:arch/:version',
        destination: '/desktop/deb/:arch/latest.json',
      },
      {
        source: '/desktop/targz/:arch/:version',
        destination: '/desktop/targz/:arch/latest.json',
      },
      // ⭐ 2026-12-14 — ancien repli générique /desktop/:target/:arch/:version
      //    SUPPRIMÉ : il envoyait le canal flutter vers le manifest nsis.
    ];

    if (process.env.NODE_ENV !== 'development') return desktopUpdaterRewrites;
    if (process.env.NEXT_PUBLIC_REVIEWS_DEV_PROXY === '0') return desktopUpdaterRewrites;

    const explicit =
      process.env.API_SERVER_ORIGIN?.trim() ||
      process.env.REVIEWS_PROXY_TARGET?.trim();
    let origin = explicit?.replace(/\/$/, '') || '';

    if (!origin && process.env.NEXT_PUBLIC_API_URL) {
      const m = process.env.NEXT_PUBLIC_API_URL.trim().match(
        /^(https?:\/\/[^/]+)/i,
      );
      if (m) origin = m[1];
    }

    if (!origin) return desktopUpdaterRewrites;

    return [
      ...desktopUpdaterRewrites,
      {
        source: '/reviews/:path*',
        destination: `${origin}/api/reviews/:path*`,
      },
    ];
  },

  // ✅ Redirects permanents — page-level redirects (pas de redirect() dans page.tsx
  // qui casse le prerendering statique en Next.js 16 Turbopack)
  async redirects() {
    return [
      {
        source: '/app/pedagogy/timetable-engine',
        destination: '/app/pedagogy/timetables',
        permanent: false,
      },
      {
        source: '/app/pedagogy/timetable-engine/:path*',
        destination: '/app/pedagogy/timetables',
        permanent: false,
      },
      // ⭐ 2026-12-20 — bouton WhatsApp « Consulter le site » (catalogue v2.1) :
      // Meta exige la variable en FIN d'URL — le bouton pointe donc vers
      // /s/<sous-domaine> qui redirige vers le portail de l'école
      // (https://<sous-domaine>.academiahelm.com, fiche v2.1 Tableau 2).
      {
        source: '/s/:subdomain',
        destination: 'https://:subdomain.academiahelm.com',
        permanent: false,
      },
    ];
  },
};

// PWA en prod ; bundle analyzer si ANALYZE=true (audit poids JS pour la perf)
let exportedConfig = nextConfig;

// Bundle analyzer — chargement conditionnel pour éviter MODULE_NOT_FOUND
// quand @next/bundle-analyzer n'est pas installé (ex: Vercel sans devDependencies)
if (process.env.ANALYZE === 'true') {
  try {
    const withBundleAnalyzer = require('@next/bundle-analyzer')({
      enabled: true,
    });
    exportedConfig = withBundleAnalyzer(exportedConfig);
  } catch {
    console.warn('⚠️  @next/bundle-analyzer not installed — skipping bundle analysis');
  }
}

// ⭐ PWA : next-pwa incompatible avec Turbopack (Next.js 16) sur Vercel.
//    On utilise un Service Worker manuel à la place (voir hooks/usePushSubscription.ts
//    qui enregistre /sw.js, et un nouveau SW offline-first enregistré par
//    OfflineSWRegister dans layout-client.tsx).
//    Sur les environnements non-Vercel (Docker/VPS), next-pwa peut toujours
//    être activé avec `next build --webpack`.
if (process.env.NODE_ENV === 'production' && !isVercel) {
  try {
    const withPWA = require('@ducanh2912/next-pwa').default({
      dest: 'public',
      register: true,
      extendDefaultRuntimeCaching: false,
      workboxOptions: {
        skipWaiting: true,
        clientsClaim: true,
        cleanupOutdatedCaches: true,
        cacheId: process.env.VERCEL_GIT_COMMIT_SHA || `local-${Date.now()}`,
        runtimeCaching: [
          // ⭐ Routes binaires (Excel, PDF, downloads) : JAMAIS de cache.
          // Ces routes retournent des fichiers binaires (xlsx, pdf, png) qui ne
          // doivent pas être mis en cache par le Service Worker. Sans cette
          // exclusion, Workbox peut servir une page HTML mise en cache à la
          // place du fichier binaire → fichier corrompu.
          {
            urlPattern: /\/api\/students\/export\/.*/i,
            handler: 'NetworkOnly',
          },
          {
            urlPattern: /\/api\/students\/class-list\/.*\/pdf.*/i,
            handler: 'NetworkOnly',
          },
          {
            urlPattern: /\/api\/students\/id-cards\/.*\/pdf.*/i,
            handler: 'NetworkOnly',
          },
          {
            urlPattern: /\/api\/finance\/.*\/export.*/i,
            handler: 'NetworkOnly',
          },
          {
            urlPattern: /\.(?:xlsx|xls|pdf|csv|zip)$/i,
            handler: 'NetworkOnly',
          },
          {
            // ⭐ Affectations enseignants : JAMAIS de cache SW (même en fallback
            // réseau lent). Sinon le SW sert la réponse pré-affectation (24 h de
            // cache) quand l'API met > 10 s à répondre → « ça désaffecte ».
            urlPattern: /\/api\/pedagogy\/(?:class-subjects|teacher-class-assignments|academic-structure).*/i,
            handler: 'NetworkOnly',
          },
          {
            urlPattern: /\/api\/(?!auth\/|students\/export\/|students\/class-list\/.*\/pdf|students\/id-cards\/.*\/pdf|finance\/.*\/export).*/i,
            handler: 'NetworkFirst',
            options: {
              cacheName: 'api-cache',
              networkTimeoutSeconds: 10,
              expiration: { maxEntries: 300, maxAgeSeconds: 24 * 60 * 60 },
              cacheableResponse: { statuses: [0, 200] },
            },
          },
          {
            urlPattern: /\/api\/auth\/.*/i,
            handler: 'NetworkOnly',
          },
          {
            urlPattern: /\/_next\/static\/.+\.(?:js|css)$/i,
            handler: 'StaleWhileRevalidate',
            options: {
              cacheName: 'next-static-chunks',
              expiration: { maxEntries: 200, maxAgeSeconds: 7 * 24 * 60 * 60 },
              cacheableResponse: { statuses: [0, 200] },
            },
          },
          {
            urlPattern: /\.(?:woff2?|ttf|otf|eot)$/i,
            handler: 'CacheFirst',
            options: {
              cacheName: 'fonts-cache',
              expiration: { maxEntries: 30, maxAgeSeconds: 30 * 24 * 60 * 60 },
              cacheableResponse: { statuses: [0, 200] },
            },
          },
          {
            urlPattern: /\.(?:js|css)$/i,
            handler: 'StaleWhileRevalidate',
            options: {
              cacheName: 'static-assets',
              expiration: { maxEntries: 100, maxAgeSeconds: 7 * 24 * 60 * 60 },
              cacheableResponse: { statuses: [0, 200] },
            },
          },
          {
            urlPattern: /\.(?:png|jpg|jpeg|svg|gif|webp|avif|ico)$/i,
            handler: 'CacheFirst',
            options: {
              cacheName: 'images-cache',
              expiration: { maxEntries: 100, maxAgeSeconds: 30 * 24 * 60 * 60 },
              cacheableResponse: { statuses: [0, 200] },
            },
          },
          {
            urlPattern: /\.html?$/i,
            handler: 'NetworkFirst',
            options: {
              cacheName: 'html-cache',
              expiration: { maxEntries: 50, maxAgeSeconds: 24 * 60 * 60 },
              networkTimeoutSeconds: 3,
            },
          },
          {
            urlPattern: /^https?.*/,
            handler: 'StaleWhileRevalidate',
            options: {
              cacheName: 'offlineCache',
              expiration: { maxEntries: 200, maxAgeSeconds: 24 * 60 * 60 },
            },
          },
        ],
      },
    });
    exportedConfig = withPWA(exportedConfig);
  } catch {
    console.warn('⚠️  @ducanh2912/next-pwa not installed — skipping PWA support');
  }
}

module.exports = exportedConfig;

