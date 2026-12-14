/**
 * Premium Landing Page Component — REFONTE LOGECO-ALIGNÉE (2026-12)
 *
 * Structure des sections réalignée section par section sur le concurrent
 * direct Logeco (logeco.africa), avec :
 *   - la PALETTE Academia Helm conservée strictement (navy #0b2f73,
 *     blue #1d4fa5, gold #f5b335) ;
 *   - NOTRE copywriting (le hero reste EXACTEMENT identique — aucune phrase
 *     de Logeco n'est reprise) ;
 *   - un MOTION DESIGN de bout en bout : compteurs animés, tabs layoutId,
 *     mockups animés, révélations au scroll partout ;
 *   - des accents MANUSCRITS (Caveat, auto-hébergée) avec soulignés SVG
 *     qui se dessinent ;
 *   - les boutons plateformes réels : Google Play (live), App Store
 *     (bientôt), Windows (live), macOS (bientôt) ;
 *   - Academia Federis mis en avant comme l'extension examens/patronat
 *     (équivalent de Logeco Exam chez le concurrent).
 *
 * Sections : Hero (copy inchangé + bande de stats SLIM « > X » en compteurs
 * animés, pré-chargées côté serveur) · Impact ·
 * Écosystème (tabs avec VRAIES captures d'écran) · Inter-établissements
 * (transferts d'élèves & patronat) · IA · CTA final + plateformes · Contact
 * · Footer.
 */
'use client';

import Link from 'next/link';
import Image from 'next/image';
import dynamic from 'next/dynamic';
import { motion, AnimatePresence, useScroll, useSpring, useTransform, useInView } from 'framer-motion';
import { useState, useEffect, useRef } from 'react';
import {
  ShieldCheck,
  WifiOff,
  GraduationCap,
  Users,
  ArrowRight,
  ArrowLeftRight,
  DoorOpen,
  BookOpen,
  Megaphone,
  TrendingUp,
  Calculator,
  ChevronLeft,
  ChevronRight,
  // Écosystème (tabs)
  GraduationCap as GradIcon,
  Banknote,
  ClipboardCheck,
  LayoutGrid,
  MessageSquare,
  Crown,
  Smartphone,
  MonitorSmartphone,
  // IA
  Sparkles,
  Brain,
  Lock,
  // Contact
  Mail,
  Phone,
  MapPin,
  // Divers
  Check,
} from 'lucide-react';
import { Header } from '@/components/ui/header-1';
import { Footer2 } from '@/components/ui/footer-2';
import { LoadingScreen } from '@/components/loading/LoadingScreen';
import { LoadingScreenMobile } from '@/components/loading/LoadingScreenMobile';

const SaraWidget = dynamic(() => import('./SaraWidget'), {
  ssr: false,
  loading: () => null,
});

// ⭐ TÉMOIGNAGES — section rétablie à la demande du promoteur (2026-12-14).
//    Composants d'origine de la landing (avis RÉELS de la plateforme,
//    chargés côté client) : carrousel d'avis publiés + grille des
//    témoignages mis en avant. Imports dynamiques pour ne pas alourdir le
//    bundle initial de la landing.
const AnimatedTestimonials = dynamic(() => import('./AnimatedTestimonials'), {
  ssr: false,
  loading: () => null,
});
const TestimonialsSection = dynamic(() => import('./TestimonialsSection'), {
  ssr: false,
  loading: () => null,
});

const fadeUp = {
  hidden: { opacity: 0, y: 24 },
  show: { opacity: 1, y: 0 },
};

const staggerContainer = {
  hidden: { opacity: 0 },
  show: {
    opacity: 1,
    transition: {
      staggerChildren: 0.12,
      delayChildren: 0.08,
    },
  },
};

// ═══════════════════════════════════════════════════════════════════════════
// DONNÉES — plateformes (liens RÉELS de /downloads, aucune invention)
// ═══════════════════════════════════════════════════════════════════════════

const PLAY_STORE_URL = 'https://play.google.com/store/apps/details?id=com.yehiortech.academiahelm';
const WINDOWS_EXE_URL = 'https://releases.academiahelm.com/desktop/nsis/x86_64/files/academia-helm_1.1.0_x64-setup.exe';
const APK_URL = 'https://releases.academiahelm.com/mobile/files/academia-helm-1.0.0.apk';

// ⭐ 2026-12-14 — URL du setup Windows résolue depuis le canal FLUTTER
// (windows_update_service.dart consulte le même manifeste). Tant que le
// canal n'a pas publié (manifeste absent / placeholder sans sha256 / URL
// Tauri), on reste sur le repli NSIS 1.1.0 — le clic télécharge toujours un
// fichier réel. Dès que build_installer.ps1 + publish_windows_installer.mjs
// publient, le landing pointe automatiquement sur le setup Flutter récent.
const FLUTTER_CANAL_MANIFEST_URL =
  'https://releases.academiahelm.com/desktop/flutter/x86_64/latest.json';

function useWindowsSetupUrl(): string {
  const [url, setUrl] = useState(WINDOWS_EXE_URL);
  useEffect(() => {
    let cancelled = false;
    fetch(FLUTTER_CANAL_MANIFEST_URL)
      .then((r) => (r.ok ? r.json() : null))
      .then((m: unknown) => {
        const manifest = m as { url?: string; sha256?: string } | null;
        if (
          !cancelled &&
          manifest &&
          typeof manifest.url === 'string' &&
          manifest.url.startsWith('https://') &&
          !!manifest.sha256 &&
          manifest.url.includes('desktop/flutter')
        ) {
          setUrl(manifest.url);
        }
      })
      .catch(() => {
        /* canal absent ou 404 → repli NSIS inchangé */
      });
    return () => {
      cancelled = true;
    };
  }, []);
  return url;
}
const FEDERIS_URL = 'https://academiafederis.academiahelm.com';

// Stats du hero (section zéro) — DYNAMIQUES : élèves impactés, écoles
// partenaires et années d'expérience sont comptés AUTOMATIQUEMENT dans la
// base de données par le backend (GET /api/public/stats →
// PublicPlatformStatsService) et récupérés par <HeroStatsRow /> au montage.
// Aucun chiffre codé en dur ici — si l'API est momentanément indisponible,
// on affiche un tiret jusqu'à la prochaine synchronisation. La 4ᵉ case
// (100 % hors connexion) est une caractéristique produit fixe.
interface PublicPlatformStats {
  studentsImpacted: number | null;
  schoolsCount: number | null;
  yearsOfExperience: number | null;
  computedAt?: string;
}

// ═══════════════════════════════════════════════════════════════════════════
// SOUS-COMPOSANTS MOTION
// ═══════════════════════════════════════════════════════════════════════════

function AnimatedHeadline({
  text,
  className,
  delay = 0,
}: {
  text: string;
  className?: string;
  delay?: number;
}) {
  const words = text.split(' ');
  return (
    <span className={`${className ?? ''} [word-break:normal] [overflow-wrap:normal] hyphens-none`}>
      {words.map((word, wordIndex) => (
        <span key={`${word}-${wordIndex}`} className="inline-flex whitespace-nowrap">
          {Array.from(word).map((char, charIndex) => {
            const globalIndex = words
              .slice(0, wordIndex)
              .reduce((acc, w) => acc + w.length, 0) + charIndex + wordIndex;
            return (
              <motion.span
                key={`${char}-${wordIndex}-${charIndex}`}
                initial={{ opacity: 0, y: 16, filter: 'blur(6px)' }}
                animate={{ opacity: 1, y: 0, filter: 'blur(0px)' }}
                transition={{
                  duration: 0.38,
                  ease: 'easeOut',
                  delay: delay + globalIndex * 0.018,
                }}
                className="inline-block will-change-transform"
              >
                {char}
              </motion.span>
            );
          })}
          {wordIndex < words.length - 1 ? <span className="inline-block">&nbsp;</span> : null}
        </span>
      ))}
    </span>
  );
}

/** Compteur animé au scroll (ease-out cubic, format fr-FR). */
function StatCounter({
  value,
  suffix = '',
  duration = 1600,
  className,
}: {
  value: number;
  suffix?: string;
  duration?: number;
  className?: string;
}) {
  const ref = useRef<HTMLSpanElement>(null);
  const inView = useInView(ref, { once: true, amount: 0.4 });
  const [count, setCount] = useState(0);

  useEffect(() => {
    if (!inView) return;
    let raf = 0;
    const start = performance.now();
    const tick = (now: number) => {
      const progress = Math.min((now - start) / duration, 1);
      const eased = 1 - Math.pow(1 - progress, 3);
      setCount(Math.round(eased * value));
      if (progress < 1) raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [inView, value, duration]);

  return (
    <span ref={ref} className={className}>
      {count.toLocaleString('fr-FR')}
      {suffix}
    </span>
  );
}

/** Note manuscrite (Caveat, auto-hébergée) + souligné SVG qui se dessine. */
function HandNote({
  children,
  className,
  tone = 'navy',
  align = 'left',
}: {
  children: React.ReactNode;
  className?: string;
  tone?: 'navy' | 'gold' | 'light';
  align?: 'left' | 'center';
}) {
  const strokeColor =
    tone === 'gold' ? '#f5b335' : tone === 'light' ? 'rgba(255,255,255,0.75)' : '#0b2f73';
  const textColor =
    tone === 'gold' ? 'text-[#a67410]' : tone === 'light' ? 'text-amber-200' : 'text-[#0b2f73]/80';
  return (
    <motion.div
      initial={{ opacity: 0, y: 8 }}
      whileInView={{ opacity: 1, y: 0 }}
      viewport={{ once: true, amount: 0.6 }}
      transition={{ duration: 0.5, ease: 'easeOut' }}
      className={`inline-flex flex-col ${align === 'center' ? 'items-center' : 'items-start'} ${className ?? ''}`}
    >
      <span
        className={`${textColor} text-xl sm:text-2xl leading-tight`}
        style={{ fontFamily: "'Caveat', 'Playwrite FR Moderne', cursive" }}
      >
        {children}
      </span>
      <svg
        viewBox="0 0 120 10"
        className={`h-2.5 w-[120px] mt-0.5 ${align === 'center' ? 'mx-auto' : ''}`}
        fill="none"
        aria-hidden
      >
        <motion.path
          d="M2 7 C 20 2, 38 9, 60 5 S 100 3, 118 6"
          stroke={strokeColor}
          strokeWidth="2.5"
          strokeLinecap="round"
          initial={{ pathLength: 0, opacity: 0 }}
          whileInView={{ pathLength: 1, opacity: 0.85 }}
          viewport={{ once: true, amount: 0.6 }}
          transition={{ duration: 0.9, delay: 0.25, ease: 'easeOut' }}
        />
      </svg>
    </motion.div>
  );
}

/**
 * Badge store universel — style officiel noir, icône plateforme réelle.
 * `soon` : badge désactivé « Bientôt disponible » + annotation manuscrite.
 */
function StoreBadge({
  platform,
  topLabel,
  mainLabel,
  href,
  soon = false,
  tone = 'dark',
}: {
  platform: 'google-play' | 'app-store' | 'windows' | 'macos';
  topLabel: string;
  mainLabel: string;
  href?: string;
  soon?: boolean;
  tone?: 'dark' | 'light';
}) {
  const iconColor =
    platform === 'google-play' ? undefined
    : platform === 'windows' ? '#60CDFF'
    : '#ffffff';
  const base = tone === 'dark'
    ? 'bg-black border-white/15 hover:bg-gray-900'
    : 'bg-white/10 border-white/25 hover:bg-white/20';

  const inner = (
    <>
      <span className="flex h-7 w-7 shrink-0 items-center justify-center">
        <PlatformGlyph platform={platform} color={iconColor} />
      </span>
      <span className="flex flex-col items-start justify-center text-left pr-1">
        <span className="text-[9px] leading-none font-light tracking-tight text-white/70">
          {topLabel}
        </span>
        <span className={`text-sm font-semibold leading-none text-white ${soon ? 'opacity-80' : ''}`}>
          {mainLabel}
        </span>
      </span>
      {soon && (
        <span
          className="ml-1 -mt-4 text-[15px] leading-none text-amber-300 rotate-[-6deg] select-none"
          style={{ fontFamily: "'Caveat', 'Playwrite FR Moderne', cursive" }}
        >
          bientôt !
        </span>
      )}
    </>
  );

  if (soon) {
    return (
      <span
        aria-disabled
        title="Bientôt disponible"
        className={`relative inline-flex h-11 cursor-default select-none items-center gap-2.5 rounded-xl border px-4 ${base} opacity-90`}
      >
        {inner}
      </span>
    );
  }

  const isExternal = href?.startsWith('http');
  return (
    <a
      href={href}
      aria-label={`${topLabel} ${mainLabel}`}
      target={isExternal ? '_blank' : undefined}
      rel={isExternal ? 'noopener noreferrer' : undefined}
      className={`inline-flex h-11 items-center gap-2.5 rounded-xl border px-4 transition-all duration-200 hover:-translate-y-0.5 hover:shadow-lg ${base}`}
    >
      {inner}
    </a>
  );
}

/** Glyphes plateforme SVG inline (logos officiels simplifiés). */
function PlatformGlyph({
  platform,
  color,
}: {
  platform: 'google-play' | 'app-store' | 'windows' | 'macos';
  color?: string;
}) {
  const common = { width: 22, height: 22, viewBox: '0 0 24 24' } as const;
  if (platform === 'google-play') {
    return (
      <svg {...common}>
        <path d="m3.609 1.814 13.126 7.39-2.647 2.647L3.609 1.814z" fill="#4285F4" />
        <path d="m20.391 12-3.656-2.796-2.933 2.933 2.933 2.933L20.391 12z" fill="#FBBC04" />
        <path d="M3.609 22.186l9.879-9.879-2.647-2.647-7.232 12.526z" fill="#EA4335" />
        <path d="m3.609 22.186 7.232-12.526L3.609 1.814v20.372z" fill="#34A853" />
      </svg>
    );
  }
  if (platform === 'windows') {
    return (
      <svg {...common}>
        <path
          fillRule="evenodd"
          clipRule="evenodd"
          d="M0 3.449L9.75 2.1V11.4H0V3.449ZM0 20.553L9.75 21.9V12.6H0V20.553ZM10.875 22.05L24 24V12.6H10.875V22.05ZM10.875 1.95V11.4H24V0L10.875 1.95Z"
          fill={color ?? '#60CDFF'}
        />
      </svg>
    );
  }
  // app-store / macos → pomme Apple
  return (
    <svg {...common}>
      <path
        d="M18.71 19.5C17.88 20.74 17 21.95 15.66 21.97C14.32 22 13.89 21.18 12.37 21.18C10.85 21.18 10.37 21.95 9.1 22C7.79 22.05 6.8 20.68 5.96 19.47C4.25 16.95 2.94 12.36 4.7 9.27C5.57 7.76 7.13 6.81 8.82 6.81C10.1 6.81 11.3 7.63 12.08 7.63C12.85 7.63 14.3 6.61 15.83 6.77C16.47 6.8 18.21 7.03 19.32 8.66C19.23 8.72 17.23 9.89 17.25 12.2C17.28 14.97 19.77 15.92 19.8 15.93C19.77 16 19.4 17.29 18.5 18.55C18.71 18.66 18.85 19.31 18.71 19.5ZM13.06 4.55C13.74 3.73 14.2 2.59 14.07 1.45C13.1 1.49 11.92 2.1 11.21 2.92C10.58 3.64 10.03 4.81 10.17 5.92C11.26 6 12.38 5.37 13.06 4.55Z"
        fill={color ?? '#ffffff'}
      />
    </svg>
  );
}

/**
 * Bande de statistiques du hero (section zéro) — bandeau PLEINE LARGEUR
 * placé au tout début du hero, AU-DESSUS de la grille (donc au-dessus de la
 * zone de l'illustration) : visible dès l'atterrissage, sans défilement.
 *
 * Trois compteurs DYNAMIQUES alimentés par la base de données
 * (GET /api/public/stats) : élèves impactés, écoles partenaires, années
 * d'expérience — le système détecte les nombres tout seul, ils évoluent donc
 * à chaque nouvelle inscription — + la caractéristique produit fixe
 * « 100 % hors connexion ».
 *
 * Format « +X » demandé par le promoteur (signe mathématique « + » collé au
 * chiffre, pas de texte) : le seuil est arrondi vers le bas (1792 élèves →
 * « +1 700 », 7 écoles → « +7 »).
 *
 * EXCEPTION — années d'expérience : l'établissement a tout juste un an ;
 * afficher « +1 an » (ou « plus d'un an ») serait inexact, le promoteur a
 * donc demandé un chiffre NU, sans aucun signe (« 1 an »).
 *
 * 🎯 COMPACITÉ : la bande est délibérément SLIM — de grands espacements
 * repoussaient les boutons « Démarrer maintenant » et « Accéder au
 * portail » sous la ligne de flottaison. Chiffres resserrés, paddings
 * réduits : les CTA restent visibles d'un coup d'œil dès l'atterrissage.
 *
 * ⚡ PERF : les chiffres sont pré-chargés côté serveur (page.tsx →
 * getPublicPlatformStats) et arrivent dans le HTML initial — plus de
 * squelette ni d'attente réseau au premier affichage. Le fetch client ne
 * sert que de filet de sécurité quand le serveur n'a rien obtenu.
 *
 * Résilience : tiret gracieux si l'API est momentanément indisponible
 * (jamais de faux chiffres).
 */

/** Seuil « marketing » arrondi vers le bas : 1792 → 1700, 147 → 140, 6 → 6. */
function statThreshold(value: number): number {
  if (value >= 1000) return Math.floor(value / 100) * 100;
  if (value >= 100) return Math.floor(value / 10) * 10;
  return value;
}

function HeroStatsRow({
  initialStats,
}: {
  initialStats?: PublicPlatformStats | null;
}) {
  const [stats, setStats] = useState<PublicPlatformStats | null>(initialStats ?? null);
  const [failed, setFailed] = useState(false);

  // Resynchronisation discrète : la page est statique (ISR 5 min) — si le
  // serveur a fourni des chiffres, on les affiche immédiatement puis on
  // resynchronise en arrière-plan pour rattraper une évolution récente ; si
  // le serveur n'a rien obtenu (backend en cold start), ce fetch EST la
  // source primaire, avec tirets gracieux en cas d'échec.
  useEffect(() => {
    let cancelled = false;
    async function refreshStats() {
      try {
        const res = await fetch('/api/public/stats');
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        const data: PublicPlatformStats = await res.json();
        // Réponse gracieuse du BFF (backend indisponible) = tous les chiffres
        // à null → traiter comme un échec plutôt qu'un faux succès.
        if (
          data.studentsImpacted == null &&
          data.schoolsCount == null &&
          data.yearsOfExperience == null
        ) {
          throw new Error('Stats momentanément indisponibles');
        }
        if (!cancelled) {
          // Ne rerendre que si les valeurs ont réellement changé — évite de
          // relancer les compteurs animés pour rien.
          setStats((prev) => {
            const same =
              prev &&
              prev.studentsImpacted === data.studentsImpacted &&
              prev.schoolsCount === data.schoolsCount &&
              prev.yearsOfExperience === data.yearsOfExperience;
            return same ? prev : data;
          });
        }
      } catch {
        // Backend en cold start ou DB endormie → tirets gracieux, mais
        // UNIQUEMENT si on n'a aucun chiffre serveur à afficher.
        if (!cancelled && !initialStats) setFailed(true);
      }
    }
    refreshStats();
    return () => {
      cancelled = true;
    };
  }, [initialStats]);

  const statCells: {
    value: number | null;
    prefix?: string;
    unit?: string;
    suffix?: string;
    label: string;
  }[] = [
    { value: stats?.studentsImpacted ?? null, prefix: '+', label: 'Élèves impactés' },
    { value: stats?.schoolsCount ?? null, prefix: '+', label: 'Écoles partenaires' },
    {
      // Chiffre nu, sans signe : un an tout juste, « +1 an » serait inexact.
      value: stats?.yearsOfExperience ?? null,
      unit: stats?.yearsOfExperience === 1 ? 'an' : 'ans',
      label: 'Années d\u2019expérience',
    },
    // Caractéristique produit — hors connexion natif (offline-first).
    { value: 100, suffix: '%', label: 'Opérations possibles hors connexion' },
  ];

  return (
    <motion.div
      initial={{ opacity: 0, y: 14 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.5, ease: 'easeOut' }}
      className="relative mb-7 md:mb-9 overflow-hidden rounded-2xl border border-white/15 bg-white/10 backdrop-blur-md"
    >
      {/* Balayage lumineux — le bandeau est vivant */}
      <motion.div
        animate={{ x: ['-45%', '145%'] }}
        transition={{ duration: 7.5, repeat: Infinity, ease: 'linear' }}
        className="pointer-events-none absolute top-0 h-full w-1/3 bg-gradient-to-r from-transparent via-white/[0.07] to-transparent"
        aria-hidden
      />
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-px">
        {statCells.map((stat) => (
          <div
            key={stat.label}
            className="relative flex flex-col items-center justify-center gap-0.5 px-3 sm:px-4 py-2.5 sm:py-3 text-center bg-white/[0.05]"
          >
            <span className="absolute top-0 left-1/2 -translate-x-1/2 h-[2px] w-10 rounded-full bg-gradient-to-r from-[#f5b335] to-[#ffd166]" />
            {/* « + » COLLÉ au chiffre (+1700, +7) — pas d'espace entre le
                signe et le nombre, l'espace reprend devant l'unité. */}
            {stat.value !== null ? (
              <p className="flex items-baseline justify-center whitespace-nowrap">
                {stat.prefix && (
                  <span className="text-lg sm:text-xl md:text-2xl font-extrabold text-[#f5b335]/90 leading-none">
                    {stat.prefix}
                  </span>
                )}
                <StatCounter
                  value={statThreshold(stat.value)}
                  duration={1100}
                  className="text-xl sm:text-2xl md:text-3xl font-extrabold text-[#f5b335] tabular-nums tracking-tight leading-none"
                />
                {stat.unit && (
                  <span className="ml-1 text-[11px] sm:text-xs font-bold text-amber-200/95">
                    {stat.unit}
                  </span>
                )}
                {stat.suffix && (
                  <span className="ml-0.5 text-base sm:text-lg font-extrabold text-[#f5b335]">
                    {stat.suffix}
                  </span>
                )}
              </p>
            ) : failed ? (
              <span
                className="text-xl sm:text-2xl md:text-3xl font-extrabold text-[#f5b335]/60 tabular-nums tracking-tight leading-none"
                aria-label="Statistique momentanément indisponible"
              >
                —
              </span>
            ) : (
              // Squelette de chargement (rare : le serveur a déjà échoué) —
              // même gabarit que le chiffre, pas de saut de mise en page.
              <span
                className="block h-6 sm:h-7 w-20 rounded-md bg-white/10 animate-pulse"
                role="status"
                aria-label="Chargement de la statistique"
              />
            )}
            <span className="text-[10px] sm:text-[11px] font-medium text-blue-100/80 leading-snug max-w-[180px]">
              {stat.label}
            </span>
          </div>
        ))}
      </div>
    </motion.div>
  );
}

// ═══════════════════════════════════════════════════════════════════════════
// BANDE DÉFILANTE — appels d'offres (composant existant, conservé)
// ═══════════════════════════════════════════════════════════════════════════

/** Établissement avec offres d'emploi */
interface BannerSchool {
  id: string;
  tenantId: string;
  name: string;
  schoolName: string;
  slug: string;
  logoUrl?: string;
  city?: string;
  country?: string;
  activeJobsCount: number;
}

/** Bande défilante animée — appels d'offres par établissement avec liens cliquables */
function RecruitmentBanner() {
  const [schools, setSchools] = useState<BannerSchool[]>([]);
  const [isLoading, setIsLoading] = useState(true);
  const [isPaused, setIsPaused] = useState(false);

  useEffect(() => {
    let cancelled = false;
    async function fetchActiveSchools() {
      try {
        const res = await fetch('/api/public/schools/with-jobs');
        if (!res.ok) { setIsLoading(false); return; }
        const data = await res.json();
        if (Array.isArray(data) && !cancelled) {
          const active = data
            .filter((s: any) => (s.activeJobsCount ?? 0) > 0)
            .map((s: any) => ({
              id: s.id,
              tenantId: s.tenantId ?? s.id,
              name: s.schoolName || s.name,
              schoolName: s.schoolName || s.name,
              slug: s.slug,
              logoUrl: s.logoUrl,
              city: s.city,
              country: s.country,
              activeJobsCount: s.activeJobsCount ?? 0,
            }));
          setSchools(active);
        }
      } catch {
        // Silently fail — banner is non-critical
      } finally {
        if (!cancelled) setIsLoading(false);
      }
    }
    fetchActiveSchools();
    return () => { cancelled = true; };
  }, []);

  if (isLoading) {
    return (
      <div className="overflow-hidden relative shadow-lg select-none z-[40]">
        <div className="absolute inset-0 bg-gradient-to-r from-[#0b2f73] via-[#103e91] to-[#1d4fa5]" />
        <div className="absolute top-0 left-0 right-0 h-[2px] bg-gradient-to-r from-transparent via-[#f5b335] to-transparent" />
        <div className="absolute bottom-0 left-0 right-0 h-[2px] bg-gradient-to-r from-transparent via-[#f5b335] to-transparent" />
        <div className="flex items-center gap-3 relative z-10 py-2.5 px-4">
          <div className="flex items-center justify-center w-7 h-7 rounded-full bg-[#f5b335] shadow-md">
            <Megaphone className="h-3.5 w-3.5 text-[#0b2f73]" />
          </div>
          <span className="text-white/70 text-sm font-medium">Chargement des appels d&apos;offres…</span>
        </div>
      </div>
    );
  }

  if (schools.length === 0) return null;

  const totalJobs = schools.reduce((sum, s) => sum + s.activeJobsCount, 0);

  const bannerItems = schools.map((school) => (
    <Link
      key={school.id}
      href={`/jobs?school=${school.slug}`}
      className="flex items-center gap-2.5 bg-white/90 hover:bg-white rounded-full px-4 py-1.5 transition-all duration-200 border border-[#f5b335]/30 hover:border-[#f5b335]/70 hover:scale-[1.03] shadow-sm hover:shadow-md shrink-0 group"
    >
      {school.logoUrl ? (
        <Image
          src={school.logoUrl}
          alt={school.name}
          width={24}
          height={24}
          className="w-6 h-6 rounded-full object-cover ring-2 ring-[#f5b335]/30"
        />
      ) : (
        <span className="w-6 h-6 rounded-full bg-[#0b2f73] flex items-center justify-center text-[10px] font-bold text-[#f5b335] ring-2 ring-[#f5b335]/30">
          {school.name.charAt(0).toUpperCase()}
        </span>
      )}
      <span className="text-[#0b2f73] text-sm font-semibold whitespace-nowrap group-hover:underline">
        {school.name}
      </span>
      {school.city && (
        <span className="text-[#1d4fa5]/60 text-xs whitespace-nowrap hidden sm:inline">
          • {school.city}
        </span>
      )}
      <span className="inline-flex items-center justify-center bg-[#0b2f73] text-[#f5b335] text-xs font-bold rounded-full min-w-[22px] h-[22px] px-1.5">
        {school.activeJobsCount}
      </span>
      <span className="text-[#0b2f73]/70 text-xs whitespace-nowrap">
        offre{school.activeJobsCount > 1 ? 's' : ''}
      </span>
    </Link>
  ));

  const duplicatedItems = [...bannerItems, ...bannerItems];

  return (
    <div
      className="overflow-hidden relative shadow-lg select-none z-[40]"
      onMouseEnter={() => setIsPaused(true)}
      onMouseLeave={() => setIsPaused(false)}
      onTouchStart={() => setIsPaused(true)}
      onTouchEnd={() => {
        setTimeout(() => setIsPaused(false), 2500);
      }}
    >
      <div className="absolute inset-0 bg-gradient-to-r from-[#0b2f73] via-[#103e91] to-[#1d4fa5]" />
      <div className="absolute inset-0 opacity-[0.04] bg-[repeating-linear-gradient(45deg,transparent,transparent_10px,rgba(255,255,255,0.1)_10px,rgba(255,255,255,0.1)_20px)]" />
      <div className="absolute inset-0 opacity-10 overflow-hidden">
        <div
          className="h-full w-1/3 bg-gradient-to-r from-transparent via-white/60 to-transparent"
          style={{ animation: 'bannerShimmer 4s ease-in-out infinite' }}
        />
      </div>
      <div className="absolute top-0 left-0 right-0 h-[2px] bg-gradient-to-r from-transparent via-[#f5b335] to-transparent" />
      <div className="absolute bottom-0 left-0 right-0 h-[2px] bg-gradient-to-r from-transparent via-[#f5b335] to-transparent" />
      <div className="hidden md:flex absolute left-0 top-0 bottom-0 z-20 items-center bg-gradient-to-r from-[#0b2f73] via-[#0b2f73] to-transparent pr-8 pl-4">
        <div className="flex items-center gap-2">
          <div className="flex items-center justify-center w-8 h-8 rounded-full bg-[#f5b335] shadow-md">
            <Megaphone className="h-4 w-4 text-[#0b2f73]" />
          </div>
          <div className="flex flex-col">
            <span className="text-[#f5b335] text-[10px] font-bold uppercase tracking-wider leading-tight">Appels d&apos;offres</span>
            <span className="text-white text-xs font-semibold leading-tight">
              {totalJobs} offre{totalJobs > 1 ? 's' : ''} • {schools.length} établis.{schools.length > 1 ? 's' : ''}
            </span>
          </div>
        </div>
      </div>
      <div className="flex md:hidden absolute left-2 top-0 bottom-0 z-20 items-center">
        <div className="flex items-center gap-1.5 bg-[#f5b335] rounded-full px-2 py-0.5">
          <Megaphone className="h-3 w-3 text-[#0b2f73]" />
          <span className="text-[#0b2f73] text-[10px] font-bold">{totalJobs}</span>
        </div>
      </div>
      <div
        className="flex items-center gap-4 relative z-10 py-2.5 pl-16 md:pl-56"
        style={{
          animation: 'bannerScroll 60s linear infinite',
          animationPlayState: isPaused ? 'paused' : 'running',
          width: 'max-content',
        }}
      >
        {duplicatedItems.map((item, i) => (
          <div key={`item-${i}`} className="flex items-center gap-4 shrink-0">
            {item}
            <span className="text-[#f5b335]/40 text-lg">|</span>
          </div>
        ))}
      </div>
      <style>{`
        @keyframes bannerShimmer {
          0% { transform: translateX(-100%); }
          100% { transform: translateX(300%); }
        }
        @keyframes bannerScroll {
          0% { transform: translateX(0); }
          100% { transform: translateX(-50%); }
        }
      `}</style>
    </div>
  );
}

// ═══════════════════════════════════════════════════════════════════════════
// ÉCOSYSTÈME — suite de produits en onglets (pattern Logeco, contenu Helm)
// ═══════════════════════════════════════════════════════════════════════════

type TabVisualKind =
  | 'mobile'
  | 'desktop'
  | 'federis'
  // Vraies captures d'écran du produit (fournies par le promoteur)
  | 'shot-scolarite'
  | 'shot-finance'
  | 'shot-examens'
  | 'shot-rh';

interface ProductTab {
  id: string;
  category: string;
  title: string;
  desc: string;
  bullets: string[];
  visual: TabVisualKind;
  ctaLabel: string;
  ctaHref: string;
  external?: boolean;
  /** Badges plateformes affichés dans l'onglet (liens réels /downloads). */
  badges?: Array<{
    platform: 'google-play' | 'app-store' | 'windows' | 'macos';
    topLabel: string;
    mainLabel: string;
    href?: string;
    soon?: boolean;
  }>;
}

const productTabs: ProductTab[] = [
  {
    id: 'mobile',
    category: 'Parents & équipes éducatives',
    title: 'L\u2019application mobile Academia Helm',
    desc: 'Toute l\u2019école dans la poche : les portails école, enseignant et parent réunis dans une seule application Android, même sans internet.',
    bullets: [
      'Portails école, enseignant et parent dans une seule app',
      'Notes, absences, paiements et annonces en temps réel',
      'Messagerie et notifications Helm Connect',
      'Mode hors connexion — synchronisation automatique',
    ],
    visual: 'mobile',
    ctaLabel: 'Découvrir l\u2019application',
    ctaHref: '/downloads',
    badges: [
      { platform: 'google-play', topLabel: 'Disponible sur', mainLabel: 'Google Play', href: PLAY_STORE_URL },
      { platform: 'app-store', topLabel: 'Télécharger sur', mainLabel: 'App Store', soon: true },
    ],
  },
  {
    id: 'desktop',
    category: 'Établissements',
    title: 'Academia Helm pour Windows — le pilotage qui reste avec vous, même sans internet.',
    desc: 'Une application pour ordinateur conçue pour le quotidien des établissements : le travail continue localement, la synchronisation reprend automatiquement au retour du réseau.',
    bullets: [
      'Interface identique à la version web — aucune prise en main',
      'Travail local lorsque la connexion devient instable',
      'Multi-caisses, reçus PDF et clôture journalière',
      'Mise à jour automatique au démarrage',
    ],
    visual: 'desktop',
    ctaLabel: 'Voir tous les téléchargements',
    ctaHref: '/downloads',
    badges: [
      { platform: 'windows', topLabel: 'Télécharger pour', mainLabel: 'Windows', href: WINDOWS_EXE_URL },
      { platform: 'macos', topLabel: 'Bientôt sur', mainLabel: 'macOS', soon: true },
    ],
  },
  {
    id: 'scolarite',
    category: 'Scolarité',
    title: 'Élèves & Scolarité',
    desc: 'Le cycle de vie scolaire complet, de la première inscription au diplôme : dossiers numériques, classes, absences et transferts tracés.',
    bullets: [
      'Admissions et réinscriptions centralisées',
      'Dossiers numériques complets par élève',
      'Absences, retards et vie scolaire',
      'Transferts inter-écoles traçables',
    ],
    visual: 'shot-scolarite',
    ctaLabel: 'Explorer ce module',
    ctaHref: '/modules',
  },
  {
    id: 'finances',
    category: 'Finances',
    title: 'Finances & Économat',
    desc: 'Maîtrisez chaque franc qui entre et sort : frais par niveau, encaissement multi-canaux, clôture journalière et reçus certifiés.',
    bullets: [
      'Frais configurables par niveau et par piste',
      'Espèces, virement et Mobile Money',
      'Paiements en ligne (FedaPay)',
      'Clôture quotidienne et trésorerie prévisionnelle',
    ],
    visual: 'shot-finance',
    ctaLabel: 'Explorer ce module',
    ctaHref: '/modules',
  },
  {
    id: 'examens',
    category: 'Évaluations',
    title: 'Examens & Bulletins',
    desc: 'De la saisie des notes aux bulletins PDF, tout le processus d\u2019évaluation est automatisé sans sacrifier la rigueur académique.',
    bullets: [
      'Saisie des notes sécurisée, par niveau scolaire',
      'Moyennes, rangs et appréciations automatiques',
      'Bulletins PDF et tableaux d\u2019honneur',
      'Conseils de classe assistés',
    ],
    visual: 'shot-examens',
    ctaLabel: 'Explorer ce module',
    ctaHref: '/modules',
  },
  {
    id: 'rh',
    category: 'Ressources humaines',
    title: 'Personnel, RH & Paie',
    desc: 'La gestion complète du capital humain de l’établissement : recrutement, contrats, absences, paie et déclarations sociales, réunis dans un module unique et épaulé par l’assistance RH de l’IA.',
    bullets: [
      'Recrutement et dossiers administratifs du personnel',
      'Contrats, absences et pointage de présence',
      'Paie mensuelle, avances et bulletins de salaire',
      'Déclarations sociales (CNSS) et coût employeur maîtrisé',
    ],
    visual: 'shot-rh',
    ctaLabel: 'Explorer ce module',
    ctaHref: '/modules',
  },
  {
    id: 'federis',
    category: 'Patronat & examens',
    title: 'Academia Federis — l\u2019extension des patronats scolaires',
    desc: 'L\u2019organisation et la gestion des examens de bout en bout pour le patronat : candidats, centres, épreuves, délibérations et publication des résultats.',
    bullets: [
      'Préparation et planification des examens',
      'Candidats, centres et épreuves coordonnés',
      'Délibérations et résultats publiés',
      'Nativement intégré à l\u2019écosystème Academia Helm',
    ],
    visual: 'federis',
    ctaLabel: 'Découvrir Academia Federis',
    ctaHref: FEDERIS_URL,
    external: true,
  },
];

// ── Vraies captures d'écran du produit (fournies par le promoteur) ─────────

/**
 * URLs préchargées au montage de la landing (voir PremiumLandingPage) —
 * le premier affichage d'un onglet est instantané, aucune attente réseau.
 */
const MODULE_SCREENSHOT_PRELOADS = [
  '/images/landing/modules/module-scolarite.webp',
  '/images/landing/modules/module-finance.webp',
  '/images/landing/modules/module-examens-tableau.webp',
  '/images/landing/modules/module-examens-niveaux.webp',
  '/images/landing/modules/module-rh.webp',
  '/images/landing/modules/bulletin-primaire.webp',
  '/images/landing/modules/bulletin-secondaire.webp',
];

/**
 * Captures de l'application mobile fournies par le promoteur (déjà
 * présentées sous forme de mockup par ses soins) — préchargées au montage
 * pour que la 1ʳᵉ rotation du carrousel soit instantanée.
 */
const MOBILE_SCREENSHOT_PRELOADS = [
  '/images/landing/mobile/app-01-splash.webp',
  '/images/landing/mobile/app-02-accueil.webp',
  '/images/landing/mobile/app-03-selection-ecole.webp',
  '/images/landing/mobile/app-04-portail.webp',
  '/images/landing/mobile/app-05-connexion.webp',
  '/images/landing/mobile/app-06-tableau-pilotage.webp',
  '/images/landing/mobile/app-07-organisation-pedagogique.webp',
  '/images/landing/mobile/app-08-module-examens.webp',
  '/images/landing/mobile/app-09-carte-benin.webp',
];

/* ── Carrousel du module Examens — écrans réels, défilement automatique ─────

 * Écrans du module Examens présentés en CARROUSEL (demande du promoteur) :
 * navigation libre autour des écrans (flèches + pastilles) ET auto-avance
 * toutes les 5 secondes pour un défilement automatique et dynamique — le
 * survol suspend le défilement, une interaction manuelle redémarre proprement
 * le compte à rebours de 5 s.
 */
const EXAMEN_SLIDES: {
  src: string;
  alt: string;
  caption: string;
  width: number;
  height: number;
  portrait?: boolean;
}[] = [
  {
    src: '/images/landing/modules/module-examens-tableau.webp',
    alt: 'Vraie capture d\'écran du tableau de bord du module Examens — évaluations, saisie des notes et bulletins',
    caption: 'Tableau de bord Examens — évaluations & bulletins',
    width: 1600,
    height: 766,
  },
  {
    src: '/images/landing/modules/module-examens-niveaux.webp',
    alt: 'Sélection du niveau dans le module Examens — filières française et anglaise',
    caption: 'Sélection du niveau — filières française et anglaise',
    width: 1600,
    height: 764,
  },
  {
    src: '/images/landing/modules/bulletin-primaire.webp',
    alt: 'Vrai bulletin PDF du primaire généré par Academia Helm',
    caption: 'Bulletin PDF — Primaire',
    width: 646,
    height: 824,
    portrait: true,
  },
  {
    src: '/images/landing/modules/bulletin-secondaire.webp',
    alt: 'Vrai bulletin PDF du secondaire généré par Academia Helm',
    caption: 'Bulletin PDF — Secondaire',
    width: 754,
    height: 838,
    portrait: true,
  },
];

function ExamensCarousel() {
  const total = EXAMEN_SLIDES.length;
  const [index, setIndex] = useState(0);
  const [direction, setDirection] = useState(1);
  const [paused, setPaused] = useState(false);
  const [timerKey, setTimerKey] = useState(0);

  const goTo = (target: number, dir: number) => {
    setDirection(dir);
    setIndex((target + total) % total);
    // Interaction manuelle → redémarre le compte à rebours des 5 s
    setTimerKey((k) => k + 1);
  };

  // ⏱ Auto-avance : toutes les 5 secondes (suspendue pendant le survol)
  useEffect(() => {
    if (paused) return;
    const id = window.setInterval(() => {
      setDirection(1);
      setIndex((i) => (i + 1) % total);
    }, 5000);
    return () => window.clearInterval(id);
  }, [paused, total]);

  const slide = EXAMEN_SLIDES[index];

  return (
    <motion.div
      animate={{ y: [0, -7, 0] }}
      transition={{ duration: 7, repeat: Infinity, ease: 'easeInOut' }}
      className="relative rounded-[1.5rem] border border-white/25 bg-white/[0.06] backdrop-blur-sm p-3 sm:p-4 shadow-[0_32px_80px_-24px_rgba(7,29,73,0.7)]"
      onMouseEnter={() => setPaused(true)}
      onMouseLeave={() => setPaused(false)}
    >
      {/* Chromie navigateur — trois points + barre d'adresse */}
      <div className="flex items-center gap-1.5 px-1 pb-2.5">
        <span className="h-2.5 w-2.5 rounded-full bg-[#ff5f57]" />
        <span className="h-2.5 w-2.5 rounded-full bg-[#febc2e]" />
        <span className="h-2.5 w-2.5 rounded-full bg-[#28c840]" />
        <span className="ml-2 flex-1 truncate rounded-full border border-white/15 bg-white/10 px-3 py-1 text-[10px] font-medium text-blue-100/70">
          app.academiahelm.com
        </span>
      </div>

      {/* Fenêtre du carrousel — les écrans défilent automatiquement */}
      <div className="relative overflow-hidden rounded-xl border border-white/15">
        <div className="relative aspect-[16/9]">
          <AnimatePresence initial={false}>
            <motion.div
              key={index}
              initial={{ opacity: 0, x: direction * 56 }}
              animate={{ opacity: 1, x: 0 }}
              exit={{ opacity: 0, x: direction * -56 }}
              transition={{ duration: 0.45, ease: 'easeOut' }}
              className={`absolute inset-0 ${slide.portrait ? 'flex items-center justify-center bg-slate-100 p-2 sm:p-3' : 'bg-white'}`}
            >
              {slide.portrait ? (
                // Bulletins PDF — page portrait centrée sur fond « visionneuse »
                <Image
                  src={slide.src}
                  alt={slide.alt}
                  width={slide.width}
                  height={slide.height}
                  sizes="(max-width: 1024px) 100vw, 50vw"
                  className="h-full w-auto object-contain rounded-sm shadow-[0_14px_36px_-12px_rgba(15,23,42,0.5)]"
                />
              ) : (
                <Image
                  src={slide.src}
                  alt={slide.alt}
                  width={slide.width}
                  height={slide.height}
                  sizes="(max-width: 1024px) 100vw, 50vw"
                  priority={index === 0}
                  className="h-full w-full object-contain"
                />
              )}
            </motion.div>
          </AnimatePresence>
        </div>

        {/* Barre de progression — le compte à rebours de 5 s est visible */}
        <div className="absolute bottom-0 left-0 right-0 h-[3px] bg-slate-200/80">
          {paused ? (
            <div className="h-full w-1/4 bg-[#f5b335]/45" />
          ) : (
            <motion.div
              key={`progress-${index}-${timerKey}`}
              initial={{ scaleX: 0 }}
              animate={{ scaleX: 1 }}
              transition={{ duration: 5, ease: 'linear' }}
              className="h-full w-full origin-left bg-gradient-to-r from-[#f5b335] to-[#ffd166]"
            />
          )}
        </div>

        {/* Flèches — navigation libre autour des écrans */}
        <button
          type="button"
          onClick={() => goTo(index - 1, -1)}
          aria-label="Écran précédent"
          className="absolute left-2 top-1/2 z-10 inline-flex h-9 w-9 -translate-y-1/2 items-center justify-center rounded-full border border-white/30 bg-[#0b2f73]/75 text-white shadow-lg backdrop-blur-md transition hover:border-[#f5b335]/70 hover:bg-[#0b2f73] focus:outline-none focus-visible:ring-2 focus-visible:ring-[#f5b335]/70"
        >
          <ChevronLeft className="h-5 w-5" />
        </button>
        <button
          type="button"
          onClick={() => goTo(index + 1, 1)}
          aria-label="Écran suivant"
          className="absolute right-2 top-1/2 z-10 inline-flex h-9 w-9 -translate-y-1/2 items-center justify-center rounded-full border border-white/30 bg-[#0b2f73]/75 text-white shadow-lg backdrop-blur-md transition hover:border-[#f5b335]/70 hover:bg-[#0b2f73] focus:outline-none focus-visible:ring-2 focus-visible:ring-[#f5b335]/70"
        >
          <ChevronRight className="h-5 w-5" />
        </button>
      </div>

      {/* Légende + compteur + pastilles cliquables */}
      <div className="flex items-center justify-between gap-3 px-1 pt-2.5">
        <span className="min-w-0 truncate text-[11px] font-bold text-blue-100/85">
          {slide.caption}
        </span>
        <span className="shrink-0 text-[10px] font-bold tabular-nums text-blue-100/60">
          {index + 1} / {total}
        </span>
      </div>
      <div className="flex items-center justify-center gap-1.5 pt-2" role="tablist" aria-label="Écrans du module Examens">
        {EXAMEN_SLIDES.map((s, i) => (
          <button
            key={s.src}
            type="button"
            onClick={() => goTo(i, i > index ? 1 : -1)}
            aria-label={s.caption}
            aria-current={i === index}
            className={`h-1.5 rounded-full transition-all duration-300 focus:outline-none focus-visible:ring-2 focus-visible:ring-[#f5b335]/70 ${
              i === index ? 'w-7 bg-[#f5b335]' : 'w-1.5 bg-white/30 hover:bg-white/60'
            }`}
          />
        ))}
      </div>
    </motion.div>
  );
}

/* ── Carrousel de l'application mobile — VRAIES captures du promoteur ──────

 * Captures réelles de l'app mobile (réalisées en mockup par le promoteur,
 * fournies le 2026-12-14) présentées en CARROUSEL : aucune châssis ni
 * maquette simulée n'est ajoutée — l'image s'affiche telle quelle.
 * Auto-avance toutes les 3 secondes (demande promoteur), suspendue au
 * survol ; navigation libre par flèches et pastilles.
 */
const MOBILE_SLIDES: {
  src: string;
  alt: string;
  caption: string;
}[] = [
  {
    src: '/images/landing/mobile/app-01-splash.webp',
    alt: "Écran de démarrage de l'application mobile Academia Helm — portail officiel sécurisé",
    caption: 'Écran de démarrage — Portail officiel sécurisé',
  },
  {
    src: '/images/landing/mobile/app-02-accueil.webp',
    alt: "Accueil de l'application mobile Academia Helm — plateforme de pilotage éducatif",
    caption: 'Accueil — Plateforme de pilotage éducatif',
  },
  {
    src: '/images/landing/mobile/app-03-selection-ecole.webp',
    alt: "Sélection de l'école dans l'application mobile — liste des établissements officiels",
    caption: "Sélection de l'école — Établissements officiels",
  },
  {
    src: '/images/landing/mobile/app-04-portail.webp',
    alt: "Accéder à votre portail — école, enseignant, parent et public",
    caption: 'Accéder à votre portail — École, enseignant, parent',
  },
  {
    src: '/images/landing/mobile/app-05-connexion.webp',
    alt: "Connexion école dans l'application mobile — accès sécurisé",
    caption: 'Connexion école — Accès sécurisé',
  },
  {
    src: '/images/landing/mobile/app-06-tableau-pilotage.webp',
    alt: "Tableau de pilotage du promoteur — effectifs, assiduité, recettes et alertes",
    caption: 'Tableau de pilotage — Effectifs & finances',
  },
  {
    src: '/images/landing/mobile/app-07-organisation-pedagogique.webp',
    alt: "Organisation pédagogique — niveaux, emplois du temps, salles et production",
    caption: 'Organisation pédagogique — Niveaux & salles',
  },
  {
    src: '/images/landing/mobile/app-08-module-examens.webp',
    alt: 'Module Examens sur mobile — maternelle, primaire et secondaire, filières française et anglaise',
    caption: 'Module Examens — FR & EN par niveau',
  },
  {
    src: '/images/landing/mobile/app-09-carte-benin.webp',
    alt: "Carte du Bénin — données éducatives officielles par département",
    caption: 'Carte du Bénin — Données éducatives officielles',
  },
];

function MobileScreensCarousel() {
  const total = MOBILE_SLIDES.length;
  const [index, setIndex] = useState(0);
  const [direction, setDirection] = useState(1);
  const [paused, setPaused] = useState(false);
  const [timerKey, setTimerKey] = useState(0);

  const goTo = (target: number, dir: number) => {
    setDirection(dir);
    setIndex((target + total) % total);
    // Interaction manuelle → redémarre le compte à rebours des 3 s
    setTimerKey((k) => k + 1);
  };

  // ⏱ Auto-avance : toutes les 3 secondes (suspendue pendant le survol)
  useEffect(() => {
    if (paused) return;
    const id = window.setInterval(() => {
      setDirection(1);
      setIndex((i) => (i + 1) % total);
    }, 3000);
    return () => window.clearInterval(id);
  }, [paused, total]);

  const slide = MOBILE_SLIDES[index];

  return (
    <motion.div
      animate={{ y: [0, -7, 0] }}
      transition={{ duration: 7, repeat: Infinity, ease: 'easeInOut' }}
      className="relative w-fit mx-auto rounded-[1.5rem] border border-white/25 bg-white/[0.06] backdrop-blur-sm p-3 sm:p-4 shadow-[0_32px_80px_-24px_rgba(7,29,73,0.7)]"
      onMouseEnter={() => setPaused(true)}
      onMouseLeave={() => setPaused(false)}
    >
      {/* Fenêtre du carrousel — les captures basculent toutes les 3 s.
          Les images du promoteur sont déjà des mockups complets : aucune
          châssis simulé n'est ajouté autour. */}
      <div className="relative mx-auto w-[236px] sm:w-[260px] overflow-hidden rounded-xl border border-white/15 bg-[#0a1d3f]/50">
        <div className="relative aspect-[420/900]">
          <AnimatePresence initial={false}>
            <motion.div
              key={index}
              initial={{ opacity: 0, x: direction * 44 }}
              animate={{ opacity: 1, x: 0 }}
              exit={{ opacity: 0, x: direction * -44 }}
              transition={{ duration: 0.4, ease: 'easeOut' }}
              className="absolute inset-0"
            >
              <Image
                src={slide.src}
                alt={slide.alt}
                width={420}
                height={900}
                sizes="(max-width: 1024px) 60vw, 260px"
                priority={index === 0}
                className="h-full w-full object-cover"
              />
            </motion.div>
          </AnimatePresence>

          {/* Barre de progression — le compte à rebours de 3 s est visible */}
          <div className="absolute bottom-0 left-0 right-0 h-[3px] bg-black/35">
            {paused ? (
              <div className="h-full w-1/3 bg-[#f5b335]/45" />
            ) : (
              <motion.div
                key={`progress-${index}-${timerKey}`}
                initial={{ scaleX: 0 }}
                animate={{ scaleX: 1 }}
                transition={{ duration: 3, ease: 'linear' }}
                className="h-full w-full origin-left bg-gradient-to-r from-[#f5b335] to-[#ffd166]"
              />
            )}
          </div>

          {/* Flèches — navigation libre autour des captures */}
          <button
            type="button"
            onClick={() => goTo(index - 1, -1)}
            aria-label="Capture précédente"
            className="absolute left-1.5 top-1/2 z-10 inline-flex h-8 w-8 -translate-y-1/2 items-center justify-center rounded-full border border-white/30 bg-[#0b2f73]/75 text-white shadow-lg backdrop-blur-md transition hover:border-[#f5b335]/70 hover:bg-[#0b2f73] focus:outline-none focus-visible:ring-2 focus-visible:ring-[#f5b335]/70"
          >
            <ChevronLeft className="h-4 w-4" />
          </button>
          <button
            type="button"
            onClick={() => goTo(index + 1, 1)}
            aria-label="Capture suivante"
            className="absolute right-1.5 top-1/2 z-10 inline-flex h-8 w-8 -translate-y-1/2 items-center justify-center rounded-full border border-white/30 bg-[#0b2f73]/75 text-white shadow-lg backdrop-blur-md transition hover:border-[#f5b335]/70 hover:bg-[#0b2f73] focus:outline-none focus-visible:ring-2 focus-visible:ring-[#f5b335]/70"
          >
            <ChevronRight className="h-4 w-4" />
          </button>
        </div>
      </div>

      {/* Légende + compteur */}
      <div className="flex items-center justify-between gap-3 px-1 pt-2.5 w-[236px] sm:w-[260px] mx-auto">
        <span className="min-w-0 truncate text-[11px] font-bold text-blue-100/85">
          {slide.caption}
        </span>
        <span className="shrink-0 text-[10px] font-bold tabular-nums text-blue-100/60">
          {index + 1} / {total}
        </span>
      </div>

      {/* Pastilles cliquables (9 écrans) */}
      <div
        className="flex items-center justify-center gap-1.5 pt-2 w-[236px] sm:w-[260px] mx-auto flex-wrap"
        role="tablist"
        aria-label="Écrans de l'application mobile"
      >
        {MOBILE_SLIDES.map((s, i) => (
          <button
            key={s.src}
            type="button"
            onClick={() => goTo(i, i > index ? 1 : -1)}
            aria-label={s.caption}
            aria-current={i === index}
            className={`h-1.5 rounded-full transition-all duration-300 focus:outline-none focus-visible:ring-2 focus-visible:ring-[#f5b335]/70 ${
              i === index ? 'w-5 bg-[#f5b335]' : 'w-1.5 bg-white/30 hover:bg-white/60'
            }`}
          />
        ))}
      </div>
    </motion.div>
  );
}

/** Cadre « navigateur » élégant qui présente une vraie capture d'écran du produit. */
function ScreenshotFrame({
  src,
  alt,
  width,
  height,
}: {
  src: string;
  alt: string;
  width: number;
  height: number;
}) {
  return (
    <motion.div
      animate={{ y: [0, -7, 0] }}
      transition={{ duration: 7, repeat: Infinity, ease: 'easeInOut' }}
      className="rounded-[1.5rem] border border-white/25 bg-white/[0.06] backdrop-blur-sm p-3 sm:p-4 shadow-[0_32px_80px_-24px_rgba(7,29,73,0.7)]"
    >
      {/* Chromie navigateur — trois points + barre d'adresse */}
      <div className="flex items-center gap-1.5 px-1 pb-2.5">
        <span className="h-2.5 w-2.5 rounded-full bg-[#ff5f57]" />
        <span className="h-2.5 w-2.5 rounded-full bg-[#febc2e]" />
        <span className="h-2.5 w-2.5 rounded-full bg-[#28c840]" />
        <span className="ml-2 flex-1 truncate rounded-full border border-white/15 bg-white/10 px-3 py-1 text-[10px] font-medium text-blue-100/70">
          app.academiahelm.com
        </span>
      </div>
      <div className="overflow-hidden rounded-xl border border-white/15 bg-white">
        <Image
          src={src}
          alt={alt}
          width={width}
          height={height}
          sizes="(max-width: 1024px) 100vw, 50vw"
          className="w-full h-auto"
        />
      </div>
    </motion.div>
  );
}

/** Visuel animé de l'onglet actif — vraies captures d'écran ou mockup stylisé. */
function TabVisual({ kind }: { kind: TabVisualKind }) {
  const shell = 'rounded-[1.75rem] border border-white/20 bg-white/[0.06] backdrop-blur-sm p-6 sm:p-8 shadow-[0_32px_80px_-24px_rgba(7,29,73,0.7)]';

  // ── Vraies captures d'écran (modules du produit, demandées par le promoteur) ──

  if (kind === 'shot-scolarite') {
    return (
      <ScreenshotFrame
        src="/images/landing/modules/module-scolarite.webp"
        alt="Vraie capture d'écran du module Élèves & Scolarité — vue d'ensemble des effectifs, préinscriptions et statuts d'admission"
        width={1600}
        height={766}
      />
    );
  }

  if (kind === 'shot-finance') {
    return (
      <ScreenshotFrame
        src="/images/landing/modules/module-finance.webp"
        alt="Vraie capture d'écran du module Finances & Économat — attendu, encaissé, taux de recouvrement et trésorerie"
        width={1600}
        height={757}
      />
    );
  }

  if (kind === 'shot-rh') {
    return (
      <ScreenshotFrame
        src="/images/landing/modules/module-rh.webp"
        alt="Vraie capture d'écran du module Personnel, RH & Paie — effectifs, contrats, paie et déclarations sociales"
        width={1600}
        height={767}
      />
    );
  }

  if (kind === 'shot-examens') {
    // Carrousel auto-rotatif (5 s) avec navigation libre — tableau de bord,
    // sélection des niveaux, puis les VRAIS bulletins PDF primaire et
    // secondaire (demande du promoteur : « naviguer autour de l'écran »).
    return <ExamensCarousel />;
  }

  if (kind === 'mobile') {
    // ⭐ 2026-12-14 (demande promoteur) — VRAIES captures de l'application
    //    mobile (images déjà réalisées en mockup par le promoteur) en
    //    carrousel qui bascule automatiquement toutes les 3 secondes. Plus
    //    de châssis smartphone simulé : les captures s'affichent telles
    //    quelles, avec légende, flèches, pastilles et barre de progression.
    return <MobileScreensCarousel />;
  }

  if (kind === 'desktop') {
    return (
      <div className={shell}>
        {/* Fenêtre desktop */}
        <motion.div
          initial={{ opacity: 0, y: 28 }}
          whileInView={{ opacity: 1, y: 0 }}
          viewport={{ once: true, amount: 0.4 }}
          transition={{ duration: 0.7, ease: 'easeOut' }}
          className="rounded-2xl overflow-hidden border border-white/15 bg-white shadow-2xl"
        >
          {/* Barre de titre */}
          <div className="flex items-center justify-between px-4 py-2.5 bg-[#0b2f73]">
            <div className="flex items-center gap-2">
              <span className="h-2.5 w-2.5 rounded-full bg-[#f5b335]" />
              <span className="text-[10px] font-semibold text-white/90">Academia Helm — Bureau</span>
            </div>
            <div className="flex items-center gap-1.5">
              <span className="h-2 w-2 rounded-full bg-white/25" />
              <span className="h-2 w-2 rounded-full bg-white/25" />
              <span className="h-2 w-2 rounded-full bg-white/25" />
            </div>
          </div>
          <div className="grid grid-cols-[86px_1fr]">
            {/* Sidebar */}
            <div className="bg-[#f8fafc] border-r border-slate-100 p-3 space-y-2.5">
              {['Accueil', 'Élèves', 'Finances', 'Examens'].map((item, i) => (
                <motion.div
                  key={item}
                  initial={{ opacity: 0, x: -10 }}
                  whileInView={{ opacity: 1, x: 0 }}
                  viewport={{ once: true, amount: 0.4 }}
                  transition={{ delay: 0.3 + i * 0.1 }}
                  className={`rounded-lg px-2 py-1.5 text-[9px] font-semibold ${i === 0 ? 'bg-[#0b2f73] text-white' : 'text-slate-500'}`}
                >
                  {item}
                </motion.div>
              ))}
            </div>
            {/* Contenu */}
            <div className="p-4">
              <div className="flex items-center justify-between mb-3">
                <p className="text-[11px] font-bold text-[#0b2f73]">Trésorerie du jour</p>
                <span className="inline-flex items-center gap-1 rounded-full bg-[#0b2f73]/8 border border-[#0b2f73]/15 px-2 py-0.5 text-[8px] font-bold text-[#0b2f73]">
                  <WifiOff className="h-2.5 w-2.5" />
                  Hors connexion OK
                </span>
              </div>
              {/* Graphe animé */}
              <div className="flex items-end gap-1.5 h-20 mb-3">
                {[38, 62, 45, 78, 56, 92, 70].map((h, i) => (
                  <motion.div
                    key={i}
                    initial={{ height: 0 }}
                    whileInView={{ height: `${h}%` }}
                    viewport={{ once: true, amount: 0.4 }}
                    transition={{ duration: 0.7, delay: 0.3 + i * 0.08, ease: 'easeOut' }}
                    className={`flex-1 rounded-t-md ${i === 5 ? 'bg-gradient-to-t from-[#f5b335] to-[#ffd166]' : 'bg-[#1d4fa5]/70'}`}
                  />
                ))}
              </div>
              <div className="grid grid-cols-3 gap-2">
                {['Encaissé', 'Dépensé', 'Solde'].map((label, i) => (
                  <div key={label} className="rounded-lg bg-slate-50 border border-slate-100 p-2">
                    <p className="text-[7px] uppercase tracking-wide text-slate-400 font-bold">{label}</p>
                    <p className="text-[11px] font-extrabold text-[#0b2f73] tabular-nums">
                      {i === 0 ? '2,4 M' : i === 1 ? '0,8 M' : '+1,6 M'}
                    </p>
                  </div>
                ))}
              </div>
            </div>
          </div>
        </motion.div>
        {/* Annotation manuscrite */}
        <div className="mt-4 flex justify-center">
          <HandNote tone="light" align="center" className="scale-90">
            fonctionne même quand internet décroche
          </HandNote>
        </div>
      </div>
    );
  }

  // federis — panneau premium navy couronne
  return (
    <div className={shell}>
      <motion.div
        initial={{ opacity: 0, y: 28 }}
        whileInView={{ opacity: 1, y: 0 }}
        viewport={{ once: true, amount: 0.4 }}
        transition={{ duration: 0.7, ease: 'easeOut' }}
        className="relative rounded-2xl overflow-hidden border border-[#f5b335]/40 bg-gradient-to-br from-[#0b1d3a] to-[#0b2f73] shadow-2xl p-5"
      >
        {/* Halo or */}
        <div className="absolute -top-10 -right-10 w-40 h-40 rounded-full bg-[#f5b335]/15 blur-3xl" />
        <div className="relative flex items-center gap-3 mb-4">
          <span className="h-10 w-10 rounded-xl bg-[#f5b335]/15 border border-[#f5b335]/40 flex items-center justify-center">
            <Crown className="h-5 w-5 text-[#f5b335]" />
          </span>
          <div>
            <p className="text-white text-sm font-bold leading-tight">Academia Federis</p>
            <p className="text-amber-200/80 text-[10px] font-semibold uppercase tracking-wider">L&apos;espace numérique des patronats</p>
          </div>
          <span className="ml-auto inline-flex items-center gap-1.5 rounded-full bg-emerald-400/15 border border-emerald-300/30 px-2 py-0.5">
            <span className="h-1.5 w-1.5 rounded-full bg-emerald-400 animate-pulse" />
            <span className="text-[8px] font-bold text-emerald-300 uppercase tracking-wide">Live</span>
          </span>
        </div>
        <div className="relative grid grid-cols-3 gap-2 mb-4">
          {[
            { v: 1240, s: '', label: 'Candidats' },
            { v: 18, s: '', label: 'Centres' },
            { v: 42, s: '', label: 'Épreuves' },
          ].map((kpi, i) => (
            <motion.div
              key={kpi.label}
              initial={{ opacity: 0, y: 12 }}
              whileInView={{ opacity: 1, y: 0 }}
              viewport={{ once: true, amount: 0.4 }}
              transition={{ duration: 0.45, delay: 0.3 + i * 0.12 }}
              className="rounded-xl bg-white/[0.07] border border-white/15 px-3 py-2.5 text-center"
            >
              <p className="text-base font-extrabold text-[#f5b335] tabular-nums">
                <StatCounter value={kpi.v} suffix={kpi.s} />
              </p>
              <p className="text-[8px] font-semibold text-blue-100/70 uppercase tracking-wide">{kpi.label}</p>
            </motion.div>
          ))}
        </div>
        <div className="relative space-y-2">
          {['Planification des compositions', 'Délibérations en cours', 'Publication des résultats'].map((step, i) => (
            <motion.div
              key={step}
              initial={{ opacity: 0, x: -14 }}
              whileInView={{ opacity: 1, x: 0 }}
              viewport={{ once: true, amount: 0.4 }}
              transition={{ duration: 0.45, delay: 0.5 + i * 0.15 }}
              className="flex items-center gap-2.5"
            >
              <span className={`h-5 w-5 rounded-full flex items-center justify-center text-[9px] font-bold ${i < 2 ? 'bg-[#f5b335] text-[#0b2f73]' : 'border border-white/30 text-white/70'}`}>
                {i < 2 ? <Check className="h-3 w-3" /> : i + 1}
              </span>
              <span className="text-[10px] text-blue-50/85 font-medium">{step}</span>
            </motion.div>
          ))}
        </div>
      </motion.div>
    </div>
  );
}

// ═══════════════════════════════════════════════════════════════════════════
// SECTION IMPACT — cartes bénéfices (pattern Logeco, copywriting Helm)
// ═══════════════════════════════════════════════════════════════════════════

const impactCards = [
  {
    icon: ClipboardCheck,
    title: 'Le secrétariat allégé',
    desc: 'Admissions, dossiers numériques, documents officiels : tout est centralisé et automatisé. Vos équipes se consacrent enfin à leurs missions pédagogiques.',
    stat: '0',
    statSuffix: ' paperasse',
    statLabel: 'dossiers égarés',
  },
  {
    icon: MessageSquare,
    title: 'Des parents connectés en continu',
    desc: 'Notes, absences, paiements et annonces officielles : les familles suivent la scolarité de leurs enfants en temps réel via Helm Connect et le portail parent.',
    stat: '24',
    statSuffix: '/7',
    statLabel: 'lien école-familles',
  },
  {
    icon: Banknote,
    title: 'Des encaissements sous contrôle',
    desc: 'Frais par niveau, Mobile Money, paiements en ligne FedaPay, reçus certifiés et clôture journalière : la trésorerie de votre établissement reste limpide.',
    stat: '100',
    statSuffix: '%',
    statLabel: 'des paiements tracés',
  },
];

// ═══════════════════════════════════════════════════════════════════════════
// SECTION IA — vision (pattern Logeco, contenu Helm : SARA live + principes)
// ═══════════════════════════════════════════════════════════════════════════

const aiPrinciples = [
  {
    icon: Users,
    title: 'Augmenter, pas remplacer',
    desc: 'L\u2019IA assiste les directions et les enseignants ; la décision reste toujours humaine.',
  },
  {
    icon: Lock,
    title: 'Données souveraines et protégées',
    desc: 'La donnée éducative est sensible : architecture multi-tenant stricte, RBAC et audit immuable avant tout.',
  },
  {
    icon: TrendingUp,
    title: 'Des décisions éclairées',
    desc: 'Des indicateurs fiables et des analyses claires pour anticiper les difficultés et agir au bon moment.',
  },
];

// ═══════════════════════════════════════════════════════════════════════════
// SECTION CONTACT — infos réelles du footer (aucune invention)
// ═══════════════════════════════════════════════════════════════════════════

const contactCards = [
  {
    icon: Mail,
    label: 'Email',
    value: 'academiahelm@gmail.com',
    href: 'mailto:academiahelm@gmail.com',
  },
  {
    icon: Phone,
    label: 'Téléphone',
    value: '+229 01 41 36 08 03',
    href: 'tel:+2290141360803',
  },
  {
    icon: MapPin,
    label: 'Adresse',
    value: 'Parakou, Bénin — Afrique de l\u2019Ouest',
    href: undefined as string | undefined,
  },
];

/**
 * ⭐ PERF (chantier GTMetrix — spéc. §1 LCP < 2,5 s) : révélation de marque
 * courte (600 ms) puis contenu — le temps du logo animé, sans tenir le
 * contenu en otage.
 */
const LANDING_MIN_LOADING_MS = 600;

export default function PremiumLandingPage({
  initialStats,
}: {
  /** Stats pré-chargées côté serveur (page.tsx) — chiffres visibles dès le premier rendu. */
  initialStats?: PublicPlatformStats | null;
}) {
  const [showContent, setShowContent] = useState(false);
  const [loadingProgress, setLoadingProgress] = useState(0);
  const [isMobile, setIsMobile] = useState(false);
  const [activeTab, setActiveTab] = useState(0);
  // ⭐ Setup Windows réel : canal Flutter (setup Inno Setup) sinon repli NSIS
  const windowsSetupUrl = useWindowsSetupUrl();

  // ⚡ PERF onglets : précharger les VRAIES captures d'écran des modules dès
  // le montage — le clic sur un onglet affiche la capture instantanément.
  useEffect(() => {
    MODULE_SCREENSHOT_PRELOADS.forEach((src) => {
      const img = new window.Image();
      img.src = src;
    });
    MOBILE_SCREENSHOT_PRELOADS.forEach((src) => {
      const img = new window.Image();
      img.src = src;
    });
  }, []);

  // Détecter mobile pour le loading screen
  useEffect(() => {
    const checkMobile = () => setIsMobile(window.innerWidth < 768);
    checkMobile();
    window.addEventListener('resize', checkMobile);
    return () => window.removeEventListener('resize', checkMobile);
  }, []);

  // ⭐ PERF : courte révélation de marque (600 ms) puis contenu — LCP < 2,5 s
  useEffect(() => {
    const startTime = Date.now();
    const totalSteps = 90;
    const stepDuration = LANDING_MIN_LOADING_MS / totalSteps;
    let currentStep = 0;

    const interval = setInterval(() => {
      currentStep++;
      const elapsed = Date.now() - startTime;

      if (elapsed >= LANDING_MIN_LOADING_MS) {
        setLoadingProgress(100);
        clearInterval(interval);
        setTimeout(() => setShowContent(true), 300);
      } else {
        const baseProgress = (currentStep / totalSteps) * 90;
        setLoadingProgress(Math.min(Math.round(baseProgress), 90));
      }
    }, stepDuration);

    return () => clearInterval(interval);
  }, []);

  const { scrollYProgress } = useScroll();
  const progress = useSpring(scrollYProgress, {
    stiffness: 120,
    damping: 24,
    mass: 0.2,
  });
  const cinemaBlueOpacity = useTransform(scrollYProgress, [0.05, 0.35], [0, 0.26]);
  const cinemaGoldOpacity = useTransform(scrollYProgress, [0.3, 0.7], [0, 0.2]);
  const cinemaNavyOpacity = useTransform(scrollYProgress, [0.62, 0.98], [0, 0.24]);

  if (!showContent) {
    const loadingMessage = { title: 'Bienvenue sur', subtitle: 'Plateforme de pilotage éducatif nouvelle génération' };

    if (isMobile) {
      return (
        <LoadingScreenMobile
          message={loadingMessage}
          progress={loadingProgress}
          showProgress={true}
          variant="pwa"
          minDuration={0}
        />
      );
    }

    return (
      <LoadingScreen
        message={loadingMessage}
        progress={loadingProgress}
        showProgress={true}
        variant="orion"
      />
    );
  }

  const currentTab = productTabs[activeTab];

  return (
    <div className="min-h-screen overflow-x-hidden bg-white text-slate-900 [word-break:normal] [overflow-wrap:normal] hyphens-none">
      <Header />

      {/* Espace pour la navbar fixe + petit espacement avant la bande */}
      <div className="h-16 md:h-18" aria-hidden />

      <RecruitmentBanner />

      <motion.div
        style={{ scaleX: progress }}
        className="fixed top-14 md:top-16 left-0 right-0 h-1 bg-gradient-to-r from-[#f5b335] via-[#ffd166] to-[#0b2f73] origin-left z-50"
      />
      <div className="fixed inset-0 pointer-events-none z-[1]">
        <motion.div
          style={{ opacity: cinemaBlueOpacity }}
          className="absolute inset-0 bg-[radial-gradient(circle_at_20%_15%,rgba(29,79,165,0.45),transparent_55%)]"
        />
        <motion.div
          style={{ opacity: cinemaGoldOpacity }}
          className="absolute inset-0 bg-[radial-gradient(circle_at_85%_40%,rgba(245,179,53,0.35),transparent_52%)]"
        />
        <motion.div
          style={{ opacity: cinemaNavyOpacity }}
          className="absolute inset-0 bg-[linear-gradient(to_bottom,transparent,rgba(11,47,115,0.28),transparent)]"
        />
      </div>

      {/* ═════════════════════════════════════════════════════════════════════ */}
      {/* HERO — copywriting Academia Helm INCHANGÉ + compteurs animés (Logeco) */}
      {/* ═════════════════════════════════════════════════════════════════════ */}
      <section className="relative overflow-hidden bg-gradient-to-br from-[#0b2f73] via-[#103e91] to-[#1d4fa5]">
        {/* 📸 Fond photographique — école africaine moderne high-tech (image
            générée, demande promoteur 2026-12-14) : posée AU-DESSUS du
            dégradé. ⭐ 2026-12-14 (3ᵉ passage) — « Mets l'opacité à 50 pour
            qu'on puisse voir » : opacité image portée à 0.50 (uniforme
            mobile + desktop) ET voile navy nettement allégé (62/38/62 →
            40/20/45) — c'est lui qui masquait l'image malgré ses 0.28 :
            visibilité effective doublée environ, l'école moderne se voit
            enfin. Titres blancs/or toujours lisibles (voile conservé). */}
        <div className="absolute inset-0 pointer-events-none" aria-hidden>
          <Image
            src="/images/hero/hero-bg-ecole-moderne.webp"
            alt=""
            fill
            priority
            sizes="100vw"
            quality={70}
            className="object-cover object-center opacity-[0.5]"
          />
          {/* Voile navy — garantit le contraste (textes blancs / or) */}
          <div className="absolute inset-0 bg-gradient-to-b from-[#0b2f73]/40 via-[#0b2f73]/20 to-[#0a1d3f]/45" />
        </div>
        {/* Décor animé — halos dérivants (conservés au-dessus du fond photo) */}
        <motion.div
          animate={{ y: [0, 24, 0], x: [0, -12, 0] }}
          transition={{ duration: 14, repeat: Infinity, ease: 'easeInOut' }}
          className="absolute -top-40 right-[-8%] w-[560px] h-[560px] rounded-full bg-[#f5b335]/10 blur-[140px] pointer-events-none"
        />
        <div className="absolute inset-0 bg-[radial-gradient(circle_at_top_right,rgba(245,179,53,0.07),transparent_45%)] pointer-events-none" />
        {/* Faisceaux lumineux diagonaux (motion design) */}
        <div className="absolute inset-0 overflow-hidden pointer-events-none" aria-hidden>
          <motion.div
            animate={{ x: ['-30%', '130%'] }}
            transition={{ duration: 11, repeat: Infinity, ease: 'linear' }}
            className="absolute top-0 h-full w-40 bg-gradient-to-r from-transparent via-white/[0.045] to-transparent -skew-x-12"
          />
        </div>

        <div className="relative z-10 max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 py-10 sm:py-12 md:py-14">
          {/* Bande de statistiques PLEINE LARGEUR — en tête du hero, au-dessus
              de la grille et de la zone d'illustration : visible dès
              l'atterrissage, sans défilement, chiffres pré-chargés côté
              serveur (format « > X » demandé par le promoteur). Bande SLIM :
              « Démarrer maintenant » et « Accéder au portail » restent
              visibles d'un coup d'œil. */}
          <HeroStatsRow initialStats={initialStats} />
          <div className="grid grid-cols-1 lg:grid-cols-2 gap-12 lg:gap-16 items-center">
            <motion.div variants={staggerContainer} initial={false} animate="show">
              {/* Badge avec ping pulse (signature conservée) */}
              <p className="inline-flex items-center gap-2 rounded-full bg-amber-400/15 border border-amber-300/40 text-amber-200 px-4 py-1.5 text-sm font-semibold mb-6">
                <span className="flex h-2 w-2 relative">
                  <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-amber-300 opacity-75" />
                  <span className="relative inline-flex rounded-full h-2 w-2 bg-amber-300" />
                </span>
                Plateforme de pilotage éducatif
              </p>

              <motion.h1 variants={fadeUp} className="text-3xl sm:text-4xl md:text-5xl lg:text-6xl font-extrabold text-white leading-tight">
                <AnimatedHeadline text="Le cockpit digital de votre établissement." />
              </motion.h1>

              <motion.p variants={fadeUp} className="mt-5 text-blue-100 text-lg leading-relaxed max-w-2xl">
                Academia Helm unifie toute la gestion scolaire dans une interface claire, élégante et robuste.
                Vous pilotez, vos équipes exécutent, l&apos;institution progresse.
              </motion.p>

              <motion.div variants={fadeUp} className="mt-7 flex flex-col sm:flex-row gap-4 w-full sm:w-auto">
                <motion.div
                  whileHover={{ y: -2, scale: 1.01 }}
                  whileTap={{ scale: 0.98 }}
                  className="relative"
                >
                  <motion.span
                    animate={{ opacity: [0.45, 0.85, 0.45], scale: [1, 1.05, 1] }}
                    transition={{ duration: 2.6, repeat: Infinity }}
                    className="absolute inset-0 rounded-full bg-amber-300/40 blur-md"
                  />
                  <Link
                    href="/signup"
                    className="relative inline-flex items-center justify-center rounded-full bg-[#f5b335] px-8 py-4 font-bold text-[#0b2f73] hover:bg-[#f7c359] transition-colors min-h-[48px] btn-shimmer"
                  >
                    Démarrer maintenant
                    <ArrowRight className="ml-2 w-4 h-4" />
                  </Link>
                </motion.div>

                <motion.div whileHover={{ y: -2 }} whileTap={{ scale: 0.98 }}>
                  <Link
                    href="/portal"
                    className="inline-flex w-full sm:w-auto items-center justify-center rounded-full border border-amber-300/40 bg-white/10 px-8 py-4 font-semibold text-white hover:bg-white/20 transition-colors min-h-[48px]"
                  >
                    Accéder au portail
                    <DoorOpen className="ml-2 w-4 h-4" />
                  </Link>
                </motion.div>
              </motion.div>

              {/* Confiance — les équipes qui vivent la plateforme (chips à icônes) */}
              <motion.div variants={fadeUp} className="mt-8 flex flex-wrap items-center gap-2.5">
                {[
                  { icon: ShieldCheck, label: 'Directions' },
                  { icon: BookOpen, label: 'Enseignants' },
                  { icon: Calculator, label: 'Comptabilité' },
                  { icon: Users, label: 'Parents' },
                ].map((role) => (
                  <span
                    key={role.label}
                    className="inline-flex items-center gap-2 rounded-full bg-white/10 border border-white/25 px-3.5 py-1.5 text-sm font-medium text-blue-100 backdrop-blur-sm"
                  >
                    <role.icon className="w-4 h-4 text-amber-300" strokeWidth={2.2} />
                    {role.label}
                  </span>
                ))}
              </motion.div>

            </motion.div>

            <motion.div
              variants={fadeUp}
              initial={false}
              animate="show"
              transition={{ duration: 0.6, delay: 0.15 }}
              className="relative"
            >
              {/* Illustration professionnelle — le cockpit Academia Helm en action */}
              <motion.div
                animate={{ y: [0, -7, 0] }}
                transition={{ duration: 7, repeat: Infinity, ease: 'easeInOut' }}
                className="rounded-[1.75rem] border border-white/25 bg-white/10 backdrop-blur-sm p-2.5 shadow-[0_32px_80px_-24px_rgba(7,29,73,0.7)]"
              >
                <Image
                  src="/images/hero/hero-illustration-tech.webp"
                  alt="Illustration — une directrice afro-américaine et son équipe dans une école moderne high-tech, écran de pilotage Academia Helm en arrière-plan"
                  width={1344}
                  height={768}
                  priority
                  sizes="(max-width: 1024px) 100vw, 50vw"
                  className="w-full h-auto rounded-[1.25rem]"
                />
              </motion.div>

              {/* Chips flottants — indicateurs clés illustrés par icônes */}
              <motion.div
                animate={{ y: [0, -8, 0] }}
                transition={{ duration: 5, repeat: Infinity, ease: 'easeInOut' }}
                className="absolute -top-5 -left-3 sm:-left-6 flex items-center gap-3 rounded-2xl bg-white shadow-xl border border-white/60 px-3.5 py-2.5"
              >
                <span className="flex h-10 w-10 items-center justify-center rounded-xl bg-gradient-to-br from-[#0b2f73] to-[#1d4fa5] shadow-md">
                  <TrendingUp className="h-5 w-5 text-amber-300" strokeWidth={2.2} />
                </span>
                <div className="leading-tight">
                  <p className="text-[13px] font-bold text-[#0b2f73]">Direction</p>
                  <p className="text-[11px] text-slate-500">Pilotage temps réel</p>
                </div>
              </motion.div>

              <motion.div
                animate={{ y: [0, 8, 0] }}
                transition={{ duration: 6, repeat: Infinity, ease: 'easeInOut', delay: 0.8 }}
                className="absolute -bottom-5 right-4 sm:-right-4 flex items-center gap-3 rounded-2xl bg-white shadow-xl border border-white/60 px-3.5 py-2.5"
              >
                <span className="flex h-10 w-10 items-center justify-center rounded-xl bg-gradient-to-br from-[#f5b335] to-[#e89a1f] shadow-md">
                  <Banknote className="h-5 w-5 text-white" strokeWidth={2.2} />
                </span>
                <div className="leading-tight">
                  <p className="text-[13px] font-bold text-[#0b2f73]">Finances</p>
                  <p className="text-[11px] text-slate-500">Encaissements suivis</p>
                </div>
              </motion.div>

              {/* Annotation manuscrite (style manuscrit demandé) */}
              <div className="absolute -top-9 right-6 hidden sm:block">
                <HandNote tone="light">
                  web · windows · android
                </HandNote>
              </div>
            </motion.div>
          </div>
        </div>
      </section>

      {/* ═════════════════════════════════════════════════════════════════════ */}
      {/* SECTION IMPACT — un pilotage qui se mesure au quotidien               */}
      {/* ═════════════════════════════════════════════════════════════════════ */}
      <section className="relative py-20 md:py-28 bg-gradient-to-b from-white via-[#f8fafc] to-white overflow-hidden">
        <div className="absolute inset-0 pointer-events-none">
          <div className="absolute -top-32 -right-32 w-[480px] h-[480px] rounded-full bg-[radial-gradient(circle,rgba(11,47,115,0.08),transparent_70%)]" />
          <div className="absolute -bottom-40 -left-32 w-[420px] h-[420px] rounded-full bg-[radial-gradient(circle,rgba(245,179,53,0.10),transparent_70%)]" />
        </div>

        <div className="relative max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.3 }}
            className="max-w-3xl mx-auto text-center mb-14 md:mb-20"
          >
            <motion.span
              variants={fadeUp}
              className="inline-flex items-center gap-2 rounded-full bg-[#0b2f73]/8 border border-[#0b2f73]/15 px-4 py-1.5 text-xs font-bold uppercase tracking-wider text-[#0b2f73] mb-5"
            >
              <Sparkles className="w-3.5 h-3.5" />
              Impact concret
            </motion.span>

            <motion.h2
              variants={fadeUp}
              className="text-3xl sm:text-4xl md:text-5xl font-extrabold text-[#0b2f73] leading-[1.15] tracking-tight"
            >
              <AnimatedHeadline text="Un pilotage qui se mesure au quotidien" delay={0.05} />
            </motion.h2>

            <motion.p
              variants={fadeUp}
              className="mt-5 text-base md:text-lg text-slate-600 leading-relaxed max-w-2xl mx-auto"
            >
              Academia Helm transforme le quotidien des établissements — du secrétariat à la salle
              de classe, jusqu&apos;au bureau de la direction.
            </motion.p>

            {/* Note manuscrite + ligne décorative dorée */}
            <motion.div variants={fadeUp} className="mt-6 flex justify-center">
              <HandNote tone="gold" align="center">
                moins de paperasse, plus d&apos;école
              </HandNote>
            </motion.div>
          </motion.div>

          {/* 3 cartes impact — stagger + hover lift */}
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.2 }}
            className="grid grid-cols-1 md:grid-cols-3 gap-5 md:gap-6"
          >
            {impactCards.map((card, idx) => (
              <motion.article
                key={card.title}
                variants={fadeUp}
                whileHover={{ y: -6 }}
                transition={{ type: 'spring', stiffness: 240, damping: 20 }}
                className="group relative rounded-3xl border border-slate-200/80 bg-white p-6 md:p-7 shadow-[0_2px_20px_-8px_rgba(11,47,115,0.10)] hover:shadow-[0_24px_60px_-20px_rgba(11,47,115,0.30)] hover:border-[#0b2f73]/30 transition-all duration-300 overflow-hidden card-shimmer"
              >
                <div className="absolute -top-20 -right-20 w-48 h-48 rounded-full bg-gradient-to-br from-[#0b2f73] to-[#1d4fa5] opacity-0 group-hover:opacity-[0.10] blur-3xl transition-opacity duration-500" />

                {/* Numéro décoratif */}
                <span className="absolute top-5 right-6 text-5xl font-black text-slate-100 group-hover:text-[#0b2f73]/8 transition-colors leading-none select-none">
                  {String(idx + 1).padStart(2, '0')}
                </span>

                <div className="relative">
                  <motion.div
                    whileHover={{ rotate: 6, scale: 1.05 }}
                    transition={{ type: 'spring', stiffness: 300, damping: 14 }}
                    className="w-14 h-14 rounded-2xl bg-gradient-to-br from-[#0b2f73] to-[#1d4fa5] flex items-center justify-center shadow-lg mb-5"
                  >
                    <card.icon className="w-6 h-6 text-white" strokeWidth={2.2} />
                  </motion.div>

                  <h3 className="text-xl font-bold text-[#0b2f73] group-hover:text-[#144798] transition-colors">
                    {card.title}
                  </h3>
                  <p className="mt-2.5 text-sm text-slate-600 leading-relaxed">
                    {card.desc}
                  </p>

                  <div className="mt-4 inline-flex items-baseline gap-1.5 rounded-full bg-slate-50 border border-slate-200 px-3 py-1.5">
                    <span className="text-sm font-extrabold text-[#0b2f73] tabular-nums">
                      {card.stat}<span className="text-[#a67410]">{card.statSuffix}</span>
                    </span>
                    <span className="text-xs text-slate-500">{card.statLabel}</span>
                  </div>
                </div>

                {/* Barre dorée animée en bas */}
                <motion.span
                  className="absolute bottom-0 left-0 h-[3px] bg-gradient-to-r from-[#f5b335] via-[#ffd166] to-[#f5b335] rounded-t-full"
                  initial={{ width: 0 }}
                  whileInView={{ width: '100%' }}
                  viewport={{ once: true }}
                  transition={{ duration: 0.8, delay: 0.2 + idx * 0.1, ease: 'easeOut' }}
                />
              </motion.article>
            ))}
          </motion.div>
        </div>
      </section>

      {/* ═════════════════════════════════════════════════════════════════════ */}
      {/* ÉCOSYSTÈME — suite de produits en onglets (pattern Logeco)            */}
      {/* ═════════════════════════════════════════════════════════════════════ */}
      <section className="relative py-20 md:py-28 bg-gradient-to-b from-[#0a1d3f] via-[#0b2f73] to-[#0a1d3f] text-white overflow-hidden">
        <div className="absolute inset-0 pointer-events-none opacity-[0.06] bg-[linear-gradient(rgba(255,255,255,0.6)_1px,transparent_1px),linear-gradient(90deg,rgba(255,255,255,0.6)_1px,transparent_1px)] [background-size:48px_48px]" />
        <motion.div
          animate={{ y: [0, 20, 0] }}
          transition={{ duration: 12, repeat: Infinity, ease: 'easeInOut' }}
          className="absolute -top-40 -left-40 w-[500px] h-[500px] rounded-full bg-[radial-gradient(circle,rgba(245,179,53,0.18),transparent_70%)]"
        />
        <div className="absolute -bottom-40 -right-40 w-[500px] h-[500px] rounded-full bg-[radial-gradient(circle,rgba(29,79,165,0.35),transparent_70%)]" />

        <div className="relative max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
          {/* En-tête */}
          <div className="flex flex-col md:flex-row md:items-end md:justify-between gap-6 mb-12 md:mb-14">
            <motion.div
              variants={staggerContainer}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.3 }}
              className="max-w-2xl"
            >
              <motion.span
                variants={fadeUp}
                className="inline-flex items-center gap-2 rounded-full bg-[#f5b335]/15 border border-[#f5b335]/30 px-4 py-1.5 text-xs font-bold uppercase tracking-wider text-[#f5b335] mb-5"
              >
                <LayoutGrid className="w-3.5 h-3.5" />
                L&apos;écosystème Academia Helm
              </motion.span>

              <motion.h2
                variants={fadeUp}
                className="text-3xl sm:text-4xl md:text-5xl font-extrabold text-white leading-[1.15] tracking-tight"
              >
                <AnimatedHeadline text="Une suite complète pour piloter toute l'institution" delay={0.03} />
              </motion.h2>

              <motion.p
                variants={fadeUp}
                className="mt-5 text-base md:text-lg text-blue-100/80 leading-relaxed"
              >
                De la première inscription au bulletin final : une seule plateforme pour toute la
                communauté éducative — sur le web, sur votre bureau et dans votre poche.
              </motion.p>
            </motion.div>

            {/* Annotation manuscrite à droite */}
            <motion.div variants={fadeUp} className="hidden md:block shrink-0">
              <HandNote tone="gold">
                chaque produit résout un vrai problème →
              </HandNote>
            </motion.div>
          </div>

          {/* Onglets — pills animées avec layoutId */}
          <div className="flex flex-wrap gap-2 mb-8" role="tablist" aria-label="Produits Academia Helm">
            {productTabs.map((tab, idx) => {
              const isActive = idx === activeTab;
              return (
                <button
                  key={tab.id}
                  role="tab"
                  aria-selected={isActive}
                  onClick={() => setActiveTab(idx)}
                  className={`relative rounded-full px-4 sm:px-5 py-2.5 text-sm font-semibold transition-colors duration-200 focus:outline-none focus-visible:ring-2 focus-visible:ring-[#f5b335]/70 ${
                    isActive ? 'text-[#0b2f73]' : 'text-blue-100/75 hover:text-white'
                  }`}
                >
                  {isActive && (
                    <motion.span
                      layoutId="ecosystem-tab-pill"
                      transition={{ type: 'spring', stiffness: 380, damping: 32 }}
                      className="absolute inset-0 rounded-full bg-[#f5b335] shadow-lg shadow-[#f5b335]/25"
                    />
                  )}
                  <span className="relative z-10 inline-flex items-center gap-2">
                    {tab.id === 'mobile' && <Smartphone className="h-4 w-4" />}
                    {tab.id === 'desktop' && <MonitorSmartphone className="h-4 w-4" />}
                    {tab.id === 'federis' && <Crown className="h-4 w-4" />}
                    {tab.id === 'scolarite' && <GradIcon className="h-4 w-4" />}
                    {tab.id === 'finances' && <Banknote className="h-4 w-4" />}
                    {tab.id === 'examens' && <ClipboardCheck className="h-4 w-4" />}
                    {tab.id === 'rh' && <Users className="h-4 w-4" />}
                    <span className="hidden sm:inline">{tab.title.split(' — ')[0]}</span>
                    <span className="sm:hidden">{tab.category}</span>
                  </span>
                </button>
              );
            })}
          </div>

          {/* Contenu de l'onglet actif — transition AnimatePresence */}
          <AnimatePresence mode="wait">
            <motion.div
              key={currentTab.id}
              initial={{ opacity: 0, y: 18 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -12 }}
              transition={{ duration: 0.35, ease: 'easeOut' }}
              className="grid grid-cols-1 lg:grid-cols-2 gap-8 lg:gap-12 items-center"
            >
              {/* Colonne texte */}
              <div>
                <span className="inline-flex items-center gap-2 rounded-full bg-white/10 border border-white/20 px-3 py-1 text-[11px] font-bold uppercase tracking-wider text-blue-100/80 mb-4">
                  {currentTab.category}
                </span>

                <h3 className="text-2xl md:text-3xl font-extrabold text-white leading-tight tracking-tight">
                  {currentTab.title}
                </h3>

                <p className="mt-4 text-base text-blue-100/80 leading-relaxed">
                  {currentTab.desc}
                </p>

                {/* Bullets animés */}
                <ul className="mt-6 space-y-3">
                  {currentTab.bullets.map((bullet, i) => (
                    <motion.li
                      key={bullet}
                      initial={{ opacity: 0, x: -14 }}
                      animate={{ opacity: 1, x: 0 }}
                      transition={{ duration: 0.4, delay: 0.15 + i * 0.09, ease: 'easeOut' }}
                      className="flex items-start gap-3 text-sm text-blue-50/90"
                    >
                      <span className="mt-0.5 inline-flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-[#f5b335]/15 border border-[#f5b335]/40">
                        <Check className="h-3 w-3 text-[#f5b335]" strokeWidth={3} />
                      </span>
                      {bullet}
                    </motion.li>
                  ))}
                </ul>

                {/* Badges plateformes (liens réels) */}
                {currentTab.badges && (
                  <motion.div
                    initial={{ opacity: 0, y: 10 }}
                    animate={{ opacity: 1, y: 0 }}
                    transition={{ duration: 0.4, delay: 0.5 }}
                    className="mt-7 flex flex-wrap items-center gap-3"
                  >
                    {currentTab.badges.map((badge) => (
                      <StoreBadge
                        key={badge.platform}
                        platform={badge.platform}
                        topLabel={badge.topLabel}
                        mainLabel={badge.mainLabel}
                        href={badge.platform === 'windows' ? windowsSetupUrl : badge.href}
                        soon={badge.soon}
                      />
                    ))}
                  </motion.div>
                )}

                {/* CTA */}
                <motion.div
                  initial={{ opacity: 0, y: 10 }}
                  animate={{ opacity: 1, y: 0 }}
                  transition={{ duration: 0.4, delay: 0.6 }}
                  className="mt-6"
                >
                  {currentTab.external ? (
                    <a
                      href={currentTab.ctaHref}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="inline-flex items-center gap-2 rounded-xl bg-[#f5b335] px-6 py-3 text-[#0b2f73] font-bold text-sm hover:bg-[#f7c359] transition-colors shadow-lg shadow-[#f5b335]/20"
                    >
                      {currentTab.ctaLabel}
                      <ArrowRight className="w-4 h-4" />
                    </a>
                  ) : (
                    <Link
                      href={currentTab.ctaHref}
                      className="inline-flex items-center gap-2 rounded-xl border border-white/30 bg-white/10 px-6 py-3 text-white font-bold text-sm hover:bg-white/20 transition-colors"
                    >
                      {currentTab.ctaLabel}
                      <ArrowRight className="w-4 h-4" />
                    </Link>
                  )}
                </motion.div>
              </div>

              {/* Colonne visuel animé */}
              <div>
                <TabVisual kind={currentTab.visual} />
              </div>
            </motion.div>
          </AnimatePresence>

          {/* Bandeau synthèse — nos stats officielles (/modules) */}
          <motion.div
            variants={fadeUp}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true }}
            className="mt-14 flex flex-wrap items-center justify-center gap-3 text-sm"
          >
            {[
              { icon: LayoutGrid, label: '9 modules intégrés' },
              { icon: Sparkles, label: '100+ fonctionnalités' },
              { icon: MonitorSmartphone, label: '1 seule plateforme — web, bureau, mobile' },
            ].map((chip) => (
              <span
                key={chip.label}
                className="inline-flex items-center gap-2 rounded-full bg-white/[0.07] border border-white/15 px-4 py-2 text-blue-100/85 font-medium"
              >
                <chip.icon className="h-4 w-4 text-[#f5b335]" />
                {chip.label}
              </span>
            ))}
            <Link
              href="/modules"
              className="inline-flex items-center gap-2 rounded-full bg-[#f5b335] px-5 py-2 font-bold text-[#0b2f73] hover:bg-[#f7c359] transition-colors"
            >
              Explorer les 9 modules
              <ArrowRight className="w-4 h-4" />
            </Link>
          </motion.div>
        </div>
      </section>

      {/* ═════════════════════════════════════════════════════════════════════ */}
      {/* SECTION INTER-ÉTABLISSEMENTS — transferts d'élèves, patronat          */}
      {/* départemental, candidats et enseignants : l'écosystème connecté.      */}
      {/* ═════════════════════════════════════════════════════════════════════ */}
      <section className="relative py-20 md:py-28 bg-gradient-to-b from-[#f8fafc] via-white to-[#f4f7fd] overflow-hidden">
        <div className="absolute inset-0 pointer-events-none">
          <div className="absolute top-24 -left-32 w-[440px] h-[440px] rounded-full bg-[radial-gradient(circle,rgba(11,47,115,0.07),transparent_70%)]" />
          <div className="absolute bottom-16 -right-28 w-[400px] h-[400px] rounded-full bg-[radial-gradient(circle,rgba(245,179,53,0.12),transparent_70%)]" />
        </div>

        <div className="relative max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
          {/* En-tête de section */}
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.3 }}
            className="max-w-3xl mx-auto text-center mb-14 md:mb-16"
          >
            <motion.span
              variants={fadeUp}
              className="inline-flex items-center gap-2 rounded-full bg-[#0b2f73]/8 border border-[#0b2f73]/15 px-4 py-1.5 text-xs font-bold uppercase tracking-wider text-[#0b2f73] mb-5"
            >
              <ArrowLeftRight className="w-3.5 h-3.5" />
              Inter-établissements
            </motion.span>

            <motion.h2
              variants={fadeUp}
              className="text-3xl sm:text-4xl md:text-5xl font-extrabold text-[#0b2f73] leading-[1.15] tracking-tight"
            >
              <AnimatedHeadline text="Des écoles interconnectées, un patronat au cœur du réseau" delay={0.04} />
            </motion.h2>

            <motion.p variants={fadeUp} className="mt-6 text-slate-600 text-lg leading-relaxed">
              Academia Helm relie les établissements en une communauté organisée : les élèves,
              les candidats et les ressources circulent d&apos;une école à l&apos;autre avec la même
              rigueur qu&apos;au sein d&apos;un même établissement, et le patronat départemental
              dispose d&apos;une vue directe sur l&apos;ensemble de son réseau.
            </motion.p>
          </motion.div>

          <div className="grid grid-cols-1 lg:grid-cols-2 gap-12 lg:gap-16 items-center">
            {/* Schéma animé — le patronat connecté aux écoles de l'écosystème */}
            <motion.div
              variants={fadeUp}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.3 }}
              className="relative mx-auto w-full max-w-[520px] aspect-[520/412]"
            >
              {/* Flux animés */}
              <svg viewBox="0 0 520 412" fill="none" className="absolute inset-0 h-full w-full" aria-hidden>
                {[
                  { x2: 100, y2: 74, delay: 0 },
                  { x2: 420, y2: 74, delay: 0.7 },
                  { x2: 88, y2: 338, delay: 1.4 },
                  { x2: 432, y2: 338, delay: 2.1 },
                ].map((line) => (
                  <motion.line
                    key={`${line.x2}-${line.y2}`}
                    x1={260}
                    y1={206}
                    x2={line.x2}
                    y2={line.y2}
                    stroke="#a67410"
                    strokeWidth={1.6}
                    strokeOpacity={0.55}
                    style={{ strokeDasharray: '5 9' }}
                    animate={{ strokeDashoffset: [0, -56] }}
                    transition={{ duration: 2.6, repeat: Infinity, ease: 'linear', delay: line.delay }}
                  />
                ))}
                {/* Lignes statiques de fond */}
                {[
                  { x2: 100, y2: 74 },
                  { x2: 420, y2: 74 },
                  { x2: 88, y2: 338 },
                  { x2: 432, y2: 338 },
                ].map((line) => (
                  <line
                    key={`bg-${line.x2}-${line.y2}`}
                    x1={260}
                    y1={206}
                    x2={line.x2}
                    y2={line.y2}
                    stroke="#0b2f73"
                    strokeOpacity={0.16}
                    strokeWidth={1.2}
                  />
                ))}
              </svg>

              {/* Nœud central — le patronat (intitulé intégré au nœud) */}
              <div className="absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2">
                <motion.div
                  animate={{ scale: [1, 1.05, 1] }}
                  transition={{ duration: 3.2, repeat: Infinity, ease: 'easeInOut' }}
                  className="flex h-[96px] w-[96px] flex-col items-center justify-center gap-0.5 rounded-full border-2 border-[#f5b335] bg-gradient-to-br from-[#0b2f73] to-[#1d4fa5] shadow-[0_18px_44px_-12px_rgba(11,47,115,0.55)] sm:h-[110px] sm:w-[110px]"
                >
                  <Crown className="h-6 w-6 text-[#f5b335] sm:h-7 sm:w-7" strokeWidth={2.2} />
                  <p className="text-center text-[11px] font-extrabold leading-tight text-white sm:text-xs">
                    Patronat
                    <br />
                    départemental
                  </p>
                </motion.div>
              </div>

              {/* Nœuds écoles — écoles tenantes de l'écosystème */}
              {[
                { left: '19.2%', top: '18%' },
                { left: '80.8%', top: '18%' },
                { left: '16.9%', top: '82%' },
                { left: '83.1%', top: '82%' },
              ].map((pos) => (
                <motion.div
                  key={pos.left}
                  initial={{ opacity: 0, scale: 0.6 }}
                  whileInView={{ opacity: 1, scale: 1 }}
                  viewport={{ once: true, amount: 0.3 }}
                  transition={{ duration: 0.5, ease: 'easeOut' }}
                  className="absolute -translate-x-1/2 -translate-y-1/2"
                  style={{ left: pos.left, top: pos.top }}
                >
                  <span className="flex h-[46px] w-[46px] sm:h-[56px] sm:w-[56px] items-center justify-center rounded-full bg-white border border-[#0b2f73]/20 shadow-md">
                    <GradIcon className="h-5 w-5 sm:h-6 sm:w-6 text-[#0b2f73]" strokeWidth={2.2} />
                  </span>
                </motion.div>
              ))}

              {/* Étiquettes de flux */}
              <span className="absolute left-[34%] top-[30%] -translate-x-1/2 -translate-y-1/2 rounded-full bg-white border border-[#0b2f73]/15 px-2.5 py-1 text-[10px] font-bold text-[#0b2f73] shadow-sm whitespace-nowrap">
                Transferts d&apos;élèves
              </span>
              <span className="absolute left-[66%] top-[30%] -translate-x-1/2 -translate-y-1/2 rounded-full bg-white border border-[#0b2f73]/15 px-2.5 py-1 text-[10px] font-bold text-[#0b2f73] shadow-sm whitespace-nowrap">
                Candidats présentés
              </span>
              <span className="absolute left-[33%] top-[70%] -translate-x-1/2 -translate-y-1/2 rounded-full bg-white border border-[#0b2f73]/15 px-2.5 py-1 text-[10px] font-bold text-[#0b2f73] shadow-sm whitespace-nowrap">
                Enseignants proposés
              </span>
              <span className="absolute left-[67%] top-[70%] -translate-x-1/2 -translate-y-1/2 rounded-full bg-white border border-[#0b2f73]/15 px-2.5 py-1 text-[10px] font-bold text-[#0b2f73] shadow-sm whitespace-nowrap">
                Demandes d&apos;information
              </span>
            </motion.div>

            {/* Quatre flux de l'écosystème */}
            <motion.div
              variants={staggerContainer}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.25 }}
              className="space-y-4"
            >
              {[
                {
                  icon: ArrowLeftRight,
                  title: 'Transferts d\u2019élèves entre écoles',
                  text: 'Le transfert d\u2019un élève d\u2019une école à une autre s\u2019effectue au sein même de l\u2019écosystème : le dossier complet accompagne l\u2019élève, sans ressaisie ni rupture d\u2019information, et le mouvement demeure tracé de bout en bout pour les deux établissements.',
                },
                {
                  icon: Crown,
                  title: 'Intégration au patronat départemental',
                  text: 'Depuis Academia Helm, le patronat est connecté à toutes les écoles de l\u2019écosystème et procède à leur intégration, département par département, au sein du patronat départemental compétent — celui du Borgou, par exemple.',
                },
                {
                  icon: ClipboardCheck,
                  title: 'Candidats présentés en temps réel',
                  text: 'Une école tenante rattachée à un patronat présente ses candidats directement depuis l\u2019application ; le patronat reçoit dynamiquement la liste des candidats ainsi soumis. Les demandes d\u2019information transitent par un circuit direct et gagnent en fluidité.',
                },
                {
                  icon: GradIcon,
                  title: 'Mobilisation des enseignants pour les examens',
                  text: 'Lorsque le patronat prépare l\u2019organisation des examens et recherche des enseignants, chaque école propose les siens depuis l\u2019écosystème Academia Helm — une mise en relation immédiate, fluide et entièrement tracée.',
                },
              ].map((feature) => (
                <motion.div
                  key={feature.title}
                  variants={fadeUp}
                  className="flex gap-4 rounded-2xl border border-[#0b2f73]/10 bg-white p-5 shadow-[0_18px_40px_-24px_rgba(11,47,115,0.3)]"
                >
                  <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-gradient-to-br from-[#0b2f73] to-[#1d4fa5] shadow-md">
                    <feature.icon className="h-5 w-5 text-[#f5b335]" strokeWidth={2.2} />
                  </span>
                  <div>
                    <h4 className="font-extrabold text-[#0b2f73] leading-snug">{feature.title}</h4>
                    <p className="mt-1.5 text-sm text-slate-600 leading-relaxed">{feature.text}</p>
                  </div>
                </motion.div>
              ))}
            </motion.div>
          </div>

          {/* Fil conducteur — l'organisation des examens du patronat (Federis) */}
          <motion.div
            variants={fadeUp}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true }}
            className="mt-12 flex justify-center"
          >
            <a
              href={FEDERIS_URL}
              target="_blank"
              rel="noopener noreferrer"
              className="inline-flex items-center gap-2.5 rounded-full border border-[#0b2f73]/15 bg-white px-5 py-2.5 text-sm font-semibold text-[#0b2f73] shadow-sm hover:shadow-md transition-shadow"
            >
              <Crown className="h-4 w-4 text-[#a67410]" />
              L&apos;organisation des examens par le patronat est portée par Academia Federis
              <ArrowRight className="h-4 w-4" />
            </a>
          </motion.div>
        </div>
      </section>

      {/* ═════════════════════════════════════════════════════════════════════ */}
      {/* SECTION IA — vision (SARA live + principes)                           */}
      {/* ═════════════════════════════════════════════════════════════════════ */}
      <section className="relative py-20 md:py-28 bg-gradient-to-b from-white via-[#f8fafc] to-white overflow-hidden">
        <div className="absolute inset-0 pointer-events-none">
          <div className="absolute top-20 -right-32 w-[420px] h-[420px] rounded-full bg-[radial-gradient(circle,rgba(245,179,53,0.12),transparent_70%)]" />
          <div className="absolute bottom-20 -left-32 w-[380px] h-[380px] rounded-full bg-[radial-gradient(circle,rgba(11,47,115,0.08),transparent_70%)]" />
        </div>

        <div className="relative max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.3 }}
            className="max-w-3xl mx-auto text-center mb-14"
          >
            <motion.span
              variants={fadeUp}
              className="inline-flex items-center gap-2 rounded-full bg-[#0b2f73]/8 border border-[#0b2f73]/15 px-4 py-1.5 text-xs font-bold uppercase tracking-wider text-[#0b2f73] mb-5"
            >
              <Brain className="w-3.5 h-3.5" />
              Notre vision de l&apos;IA
            </motion.span>

            <motion.h2
              variants={fadeUp}
              className="text-3xl sm:text-4xl md:text-5xl font-extrabold text-[#0b2f73] leading-[1.15] tracking-tight"
            >
              <AnimatedHeadline text="L'IA au service du pilotage éducatif" delay={0.04} />
            </motion.h2>

            <motion.p
              variants={fadeUp}
              className="mt-5 text-base md:text-lg text-slate-600 leading-relaxed max-w-2xl mx-auto"
            >
              Nous croyons en une IA discrète, utile et responsable : elle fait gagner du temps aux
              équipes éducatives, éclaire les décisions de la direction — et ne remplace personne.
            </motion.p>

            <motion.div variants={fadeUp} className="mt-6 flex justify-center">
              <HandNote tone="navy" align="center">
                l&apos;IA n&apos;est pas un gadget — essayez SARA en bas de page !
              </HandNote>
            </motion.div>
          </motion.div>

          {/* 3 principes */}
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.2 }}
            className="grid grid-cols-1 md:grid-cols-3 gap-5 md:gap-6"
          >
            {aiPrinciples.map((p, idx) => (
              <motion.article
                key={p.title}
                variants={fadeUp}
                whileHover={{ y: -6 }}
                transition={{ type: 'spring', stiffness: 240, damping: 20 }}
                className="group relative rounded-3xl border border-slate-200/80 bg-white p-6 md:p-7 shadow-[0_2px_20px_-8px_rgba(11,47,115,0.10)] hover:shadow-[0_24px_60px_-20px_rgba(11,47,115,0.30)] transition-all duration-300 overflow-hidden"
              >
                <div className="absolute -top-20 -right-20 w-48 h-48 rounded-full bg-gradient-to-br from-[#f5b335] to-[#e89a1f] opacity-0 group-hover:opacity-[0.12] blur-3xl transition-opacity duration-500" />

                <div className="relative flex items-start gap-4">
                  <span className="shrink-0 w-12 h-12 rounded-2xl bg-gradient-to-br from-[#0b2f73] to-[#1d4fa5] flex items-center justify-center shadow-lg">
                    <p.icon className="w-5 h-5 text-amber-300" strokeWidth={2.2} />
                  </span>
                  <div>
                    <h3 className="text-lg font-bold text-[#0b2f73]">{p.title}</h3>
                    <p className="mt-2 text-sm text-slate-600 leading-relaxed">{p.desc}</p>
                  </div>
                </div>

                <span className="absolute bottom-0 left-0 h-[3px] w-0 group-hover:w-full bg-gradient-to-r from-[#f5b335] to-[#ffd166] transition-all duration-500" />
                <span className="sr-only">{idx + 1}</span>
              </motion.article>
            ))}
          </motion.div>

          {/* Bandeau intégration — SARA live */}
          <motion.div
            variants={fadeUp}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true }}
            className="mt-10 rounded-3xl border border-[#0b2f73]/15 bg-gradient-to-r from-[#0b2f73] to-[#144798] p-6 md:p-8 flex flex-col md:flex-row items-start md:items-center gap-5 overflow-hidden relative"
          >
            <div className="absolute -top-16 right-10 w-56 h-56 rounded-full bg-[#f5b335]/15 blur-3xl pointer-events-none" />
            <span className="relative shrink-0 inline-flex items-center justify-center w-14 h-14 rounded-2xl bg-[#f5b335]/15 border border-[#f5b335]/40">
              <Sparkles className="w-6 h-6 text-[#f5b335]" />
            </span>
            <div className="relative flex-1">
              <p className="text-white font-bold text-lg leading-snug">
                SARA — l&apos;assistante conversationnelle d&apos;Academia Helm
              </p>
              <p className="mt-1 text-sm text-blue-100/80 leading-relaxed">
                Posez vos questions sur la plateforme : SARA répond instantanément, en français,
                directement depuis votre navigateur.
              </p>
            </div>
            <span className="relative inline-flex items-center gap-2 rounded-full bg-emerald-400/15 border border-emerald-300/30 px-4 py-2">
              <span className="h-2 w-2 rounded-full bg-emerald-400 animate-pulse" />
              <span className="text-xs font-bold text-emerald-300 uppercase tracking-wider">Live — discutez avec elle ↓</span>
            </span>
          </motion.div>
        </div>
      </section>

      {/* ═════════════════════════════════════════════════════════════════════ */}
      {/* SECTION TÉMOIGNAGES — RÉTABLIE à la demande du promoteur (2026-12-14) */}
      {/* Avis RÉELS de la plateforme (API reviews) : carrousel animé + grille */}
      {/* des témoignages mis en avant — composants d'origine de la landing.   */}
      {/* ═════════════════════════════════════════════════════════════════════ */}
      <section className="relative py-20 md:py-28 bg-gradient-to-b from-white via-[#f8fafc] to-white overflow-hidden">
        <div className="absolute inset-0 pointer-events-none">
          <div className="absolute top-24 -left-32 w-[420px] h-[420px] rounded-full bg-[radial-gradient(circle,rgba(11,47,115,0.08),transparent_70%)]" />
          <div className="absolute bottom-24 -right-32 w-[400px] h-[400px] rounded-full bg-[radial-gradient(circle,rgba(245,179,53,0.12),transparent_70%)]" />
        </div>

        <div className="relative max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
          {/* En-tête */}
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.3 }}
            className="max-w-3xl mx-auto text-center mb-12 md:mb-16"
          >
            <motion.span
              variants={fadeUp}
              className="inline-flex items-center gap-2 rounded-full bg-[#0b2f73]/8 border border-[#0b2f73]/15 px-4 py-1.5 text-xs font-bold uppercase tracking-wider text-[#0b2f73] mb-5"
            >
              <MessageSquare className="w-3.5 h-3.5" />
              Témoignages
            </motion.span>

            <motion.h2
              variants={fadeUp}
              className="text-3xl sm:text-4xl md:text-5xl font-extrabold text-[#0b2f73] leading-[1.15] tracking-tight"
            >
              <AnimatedHeadline text="Ils pilotent leur établissement avec Academia Helm" delay={0.04} />
            </motion.h2>

            <motion.p
              variants={fadeUp}
              className="mt-5 text-base md:text-lg text-slate-600 leading-relaxed"
            >
              Directions, enseignants, parents : découvrez ce que la communauté éducative
              dit de la plateforme — des avis réels, vérifiés puis publiés.
            </motion.p>

            <motion.div variants={fadeUp} className="mt-6 flex justify-center">
              <HandNote tone="gold" align="center">
                merci pour votre confiance
              </HandNote>
            </motion.div>
          </motion.div>

          {/* Carrousel des avis publiés (composant d'origine de la landing) */}
          <AnimatedTestimonials />

          {/* Grille des témoignages mis en avant (composant d'origine) */}
          <div className="mt-12 md:mt-16">
            <TestimonialsSection limit={3} featured={true} />
          </div>
        </div>
      </section>

      {/* ═════════════════════════════════════════════════════════════════════ */}
      {/* CTA FINAL — H2 Helm inchangé + 4 boutons plateformes réels            */}
      {/* ═════════════════════════════════════════════════════════════════════ */}
      <section className="py-16 md:py-20 bg-gradient-to-r from-[#0b2f73] to-[#144798] text-white relative overflow-hidden">
        {/* Faisceau lumineux balayant */}
        <div className="absolute inset-0 overflow-hidden pointer-events-none" aria-hidden>
          <motion.div
            animate={{ x: ['-40%', '140%'] }}
            transition={{ duration: 9, repeat: Infinity, ease: 'linear' }}
            className="absolute top-0 h-full w-32 bg-gradient-to-r from-transparent via-white/[0.05] to-transparent -skew-x-12"
          />
        </div>

        <div className="relative max-w-4xl mx-auto px-4 sm:px-6 lg:px-8 text-center">
          <motion.div
            animate={{ y: [0, -5, 0], rotate: [0, -6, 0, 6, 0] }}
            transition={{ duration: 5, repeat: Infinity, ease: 'easeInOut' }}
            className="inline-flex items-center justify-center w-16 h-16 rounded-2xl bg-amber-400/20 border border-amber-300/40 mb-5"
          >
            <GraduationCap className="w-8 h-8 text-amber-300" />
          </motion.div>
          <h2 className="text-3xl md:text-5xl font-extrabold">
            <AnimatedHeadline text="Passez au pilotage scolaire nouvelle génération" delay={0.03} />
          </h2>
          <p className="mt-4 text-blue-100 text-lg">
            Équipez votre établissement d&apos;un système fiable, élégant et prêt pour la croissance.
          </p>

          {/* Annotation manuscrite */}
          <div className="mt-6 flex justify-center">
            <HandNote tone="light" align="center">
              déjà disponible sur vos écrans préférés
            </HandNote>
          </div>

          {/* Boutons plateformes — Play ✔ · App Store bientôt · Windows ✔ · macOS bientôt */}
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true }}
            className="mt-8 flex flex-wrap items-center justify-center gap-3.5"
          >
            <motion.span variants={fadeUp}>
              <StoreBadge platform="google-play" topLabel="Disponible sur" mainLabel="Google Play" href={PLAY_STORE_URL} />
            </motion.span>
            <motion.span variants={fadeUp}>
              <StoreBadge platform="app-store" topLabel="Télécharger sur" mainLabel="App Store" soon />
            </motion.span>
            <motion.span variants={fadeUp}>
              <StoreBadge platform="windows" topLabel="Télécharger pour" mainLabel="Windows" href={windowsSetupUrl} />
            </motion.span>
            <motion.span variants={fadeUp}>
              <StoreBadge platform="macos" topLabel="Bientôt sur" mainLabel="macOS" soon />
            </motion.span>
          </motion.div>

          {/* APK direct (lien réel) */}
          <motion.p
            variants={fadeUp}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true }}
            className="mt-4 text-xs text-blue-100/60"
          >
            Installation directe Android possible —{' '}
            <a href={APK_URL} className="underline underline-offset-2 hover:text-amber-200 transition-colors">
              télécharger l&apos;APK
            </a>
            {' '}(également sur la page <Link href="/downloads" className="underline underline-offset-2 hover:text-amber-200 transition-colors">téléchargements</Link>)
          </motion.p>

          {/* Vous êtes un établissement ? */}
          <motion.div
            variants={fadeUp}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true }}
            className="mt-9 flex flex-col sm:flex-row gap-4 justify-center items-center"
          >
            <span className="text-sm font-semibold text-amber-200">Vous êtes un établissement ?</span>
            <div className="flex flex-col sm:flex-row gap-4">
              <motion.div whileHover={{ y: -2 }} whileTap={{ scale: 0.98 }}>
                <Link
                  href="/signup"
                  className="inline-flex items-center justify-center rounded-xl bg-[#f5b335] px-8 py-3.5 font-bold text-[#0b2f73] hover:bg-[#f7c359] transition-colors min-h-[48px]"
                >
                  Créer mon établissement
                </Link>
              </motion.div>
              <motion.div whileHover={{ y: -2 }} whileTap={{ scale: 0.98 }}>
                <Link
                  href="/portal"
                  className="inline-flex items-center justify-center rounded-xl border border-white/40 bg-white/10 px-8 py-3.5 font-semibold hover:bg-white/20 transition-colors min-h-[48px]"
                >
                  Accéder à un portail
                </Link>
              </motion.div>
            </div>
          </motion.div>
        </div>
      </section>

      {/* ═════════════════════════════════════════════════════════════════════ */}
      {/* CONTACT — infos réelles (email · téléphone · adresse)                 */}
      {/* ═════════════════════════════════════════════════════════════════════ */}
      <section className="relative py-20 md:py-24 bg-gradient-to-b from-[#f8fafc] to-white overflow-hidden">
        <div className="relative max-w-5xl mx-auto px-4 sm:px-6 lg:px-8">
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.3 }}
            className="max-w-2xl mx-auto text-center mb-12"
          >
            <motion.span
              variants={fadeUp}
              className="inline-flex items-center gap-2 rounded-full bg-[#0b2f73]/8 border border-[#0b2f73]/15 px-4 py-1.5 text-xs font-bold uppercase tracking-wider text-[#0b2f73] mb-5"
            >
              <Mail className="w-3.5 h-3.5" />
              Contact
            </motion.span>

            <motion.h2
              variants={fadeUp}
              className="text-3xl sm:text-4xl md:text-5xl font-extrabold text-[#0b2f73] leading-[1.15] tracking-tight"
            >
              <AnimatedHeadline text="Discutons de votre établissement" delay={0.04} />
            </motion.h2>

            <motion.p
              variants={fadeUp}
              className="mt-5 text-base md:text-lg text-slate-600 leading-relaxed"
            >
              Une question, une démonstration, un partenariat ? Notre équipe vous répond.
            </motion.p>
          </motion.div>

          {/* Cartes contact — stagger */}
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.2 }}
            className="grid grid-cols-1 sm:grid-cols-3 gap-4 md:gap-5"
          >
            {contactCards.map((card) => {
              const Wrapper = card.href ? 'a' : 'div';
              return (
                <motion.div key={card.label} variants={fadeUp} whileHover={{ y: -5 }}>
                  <Wrapper
                    {...(card.href
                      ? { href: card.href, ...(card.href.startsWith('http') ? { target: '_blank', rel: 'noopener noreferrer' } : {}) }
                      : {})}
                    className="block rounded-2xl border border-slate-200/80 bg-white p-5 shadow-[0_2px_16px_-8px_rgba(11,47,115,0.12)] hover:border-[#0b2f73]/30 hover:shadow-[0_20px_50px_-20px_rgba(11,47,115,0.3)] transition-all duration-300"
                  >
                    <span className="inline-flex h-11 w-11 items-center justify-center rounded-xl bg-gradient-to-br from-[#0b2f73] to-[#1d4fa5] mb-4">
                      <card.icon className="h-5 w-5 text-amber-300" />
                    </span>
                    <p className="text-xs font-bold uppercase tracking-wider text-slate-400">{card.label}</p>
                    <p className="mt-1 text-sm font-semibold text-[#0b2f73] break-words">{card.value}</p>
                  </Wrapper>
                </motion.div>
              );
            })}
          </motion.div>

          {/* CTA page contact */}
          <motion.div
            variants={fadeUp}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true }}
            className="mt-10 flex justify-center"
          >
            <motion.div whileHover={{ y: -2 }} whileTap={{ scale: 0.98 }}>
              <Link
                href="/contact"
                className="inline-flex items-center gap-2 rounded-xl bg-[#0b2f73] px-8 py-3.5 font-bold text-white hover:bg-[#144798] transition-colors min-h-[48px] shadow-lg shadow-[#0b2f73]/20"
              >
                Nous contacter
                <ArrowRight className="w-4 h-4" />
              </Link>
            </motion.div>
          </motion.div>
        </div>
      </section>

      <div
        id="hero-cta-sticky"
        className="fixed bottom-4 left-1/2 -translate-x-1/2 z-40 md:hidden w-[calc(100%-2rem)] max-w-md"
      >
        <motion.div
          initial={{ y: 20, opacity: 0 }}
          animate={{ y: 0, opacity: 1 }}
          transition={{ duration: 0.45, ease: 'easeOut' }}
          className="backdrop-blur-md bg-[#0b2f73]/90 border border-amber-300/30 rounded-2xl p-2 shadow-2xl"
        >
          <Link
            href="/signup"
            className="w-full inline-flex items-center justify-center rounded-xl bg-[#f5b335] px-5 py-3 font-bold text-[#0b2f73] min-h-[48px]"
          >
            Démarrer Academia Helm
            <ArrowRight className="ml-2 w-4 h-4" />
          </Link>
        </motion.div>
      </div>

      <Footer2 />

      <SaraWidget />
    </div>
  );
}
