/**
 * Premium Landing Page Component — Refonte intégrale 2026-12
 *
 * ⭐ Refonte design demandée par le promoteur : s'inspirer EXACTEMENT de la
 * structure visuelle de stevensakpovi.vercel.app (référence fournie), tout en
 * conservant STRICTEMENT la palette Academia Helm (navy #0a1d3f / #0b2f73,
 * bleu #1d4fa5, or #f5b335, clair #f5f6fa) :
 *
 *   - Typographie Sora (display, locale) + Inter (texte) ;
 *   - Sections alternées sombre / clair avec grilles subtiles 64px ;
 *   - Eyebrows majuscules très espacées, titres serrés, corps de texte aéré ;
 *   - Boutons pilule avec flèche qui glisse au survol ;
 *   - Cartes bordées fines (hover bordure or), pastilles icônes ;
 *   - Bande marquee défilante (or), grands numéros d'étapes 01-06,
 *     FAQ accordéon +/−, carte « verre glacé » sous la vidéo du hero,
 *     avis 4,9/5 avec étoiles, séparateurs fondus.
 *
 * Contenu et fonctionnalités conservés : loading screen (600 ms), header
 * (boutons d'origine), bandeau recrutement, barre de progression, vidéo de
 * présentation, modules bento, tarification 4 plans, avis vérifiés
 * (ReviewsSection), CTA mobile collant, footer dynamique, Sara Widget.
 *
 * Palette : Navy #0b2f73, Blue #1d4fa5, Gold #f5b335
 */
'use client';

import Link from 'next/link';
import Image from 'next/image';
import dynamic from 'next/dynamic';
import { motion, useScroll, useSpring } from 'framer-motion';
import { useState, useEffect } from 'react';
import {
  ShieldCheck,
  Users,
  ArrowRight,
  DoorOpen,
  Megaphone,
  Star,
  Plus,
  CircleX,
  Eye,
  Wallet,
  HeartHandshake,
  School,
  GraduationCap,
  Landmark,
  // Modules bento icons
  GraduationCap as GradIcon,
  Banknote,
  ClipboardCheck,
  LayoutGrid,
  UserCog,
  MessageSquare,
  UtensilsCrossed,
  Shield,
  // Trust / reassurance
  Gauge,
  Lock,
  Sparkles,
} from 'lucide-react';
import { Header } from '@/components/ui/header-1';
import { Footer2 } from '@/components/ui/footer-2';
import { LoadingScreen } from '@/components/loading/LoadingScreen';
import { LoadingScreenMobile } from '@/components/loading/LoadingScreenMobile';

const SaraWidget = dynamic(() => import('./SaraWidget'), {
  ssr: false,
  loading: () => null,
});

const ReviewsSection = dynamic(() => import('@/components/landing/ReviewsSection'), {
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

/* ─────────────────────────────────────────────────────────────────────────
 * DONNÉES — modules bento (contenu conservé, présentation refondue)
 * ───────────────────────────────────────────────────────────────────────── */
type ModuleTone = 'navy' | 'gold' | 'emerald' | 'indigo' | 'rose' | 'sky' | 'violet' | 'amber';
interface ModuleItem {
  title: string;
  text: string;
  icon: typeof Users;
  tone: ModuleTone;
  span?: 'wide' | 'tall' | 'normal';
  featured?: boolean;
}

/**
 * Sur fond navy, les pastilles de la référence sont des chips translucides
 * (fond /12, icône claire) — on décline la même idée avec les teintes AH.
 */
const moduleToneClasses: Record<ModuleTone, { bg: string; ring: string; text: string }> = {
  navy:    { bg: 'bg-[#9db9f0]/12',  ring: 'ring-[#9db9f0]/25',  text: 'text-[#9db9f0]' },
  gold:    { bg: 'bg-[#f5b335]/15',  ring: 'ring-[#f5b335]/35',  text: 'text-[#f5b335]' },
  emerald: { bg: 'bg-emerald-400/12', ring: 'ring-emerald-300/30', text: 'text-emerald-300' },
  indigo:  { bg: 'bg-indigo-300/12',  ring: 'ring-indigo-300/30',  text: 'text-indigo-300' },
  rose:    { bg: 'bg-rose-300/12',    ring: 'ring-rose-300/30',    text: 'text-rose-300' },
  sky:     { bg: 'bg-sky-300/12',     ring: 'ring-sky-300/30',     text: 'text-sky-300' },
  violet:  { bg: 'bg-violet-300/12',  ring: 'ring-violet-300/30',  text: 'text-violet-300' },
  amber:   { bg: 'bg-amber-300/12',   ring: 'ring-amber-300/30',   text: 'text-amber-300' },
};

const modules: ModuleItem[] = [
  {
    title: 'Élèves & Scolarité',
    text: 'Admissions, dossiers numériques, absences, transferts inter-écoles, documents officiels, suivi complet du cycle scolaire.',
    icon: GradIcon,
    tone: 'navy',
    span: 'wide',
    featured: true,
  },
  {
    title: 'Finances & Économat',
    text: 'Paiements, recouvrement, dépenses, trésorerie, clôtures journalières et reçus certifiés.',
    icon: Banknote,
    tone: 'gold',
    span: 'normal',
  },
  {
    title: 'Examens & Bulletins',
    text: 'Saisie des notes, calculs automatiques, bulletins PDF, conseils de classe et audits académiques.',
    icon: ClipboardCheck,
    tone: 'indigo',
    span: 'normal',
  },
  {
    title: 'Organisation pédagogique',
    text: 'Classes, matières, emploi du temps, cahiers de texte, plans de leçon et stocks de matériel.',
    icon: LayoutGrid,
    tone: 'emerald',
    span: 'tall',
    featured: true,
  },
  {
    title: 'RH & Personnel',
    text: 'Contrats, présence, paie, CNSS, rôles, habilitations, organigramme et recrutement assisté par IA.',
    icon: UserCog,
    tone: 'rose',
    span: 'normal',
  },
  {
    title: 'Helm Connect',
    text: 'Messagerie interne, canaux, appels audio & vidéo, annonces, discussions privées et automatiques par classe et niveau.',
    icon: MessageSquare,
    tone: 'sky',
    span: 'normal',
  },
  {
    title: 'Vie Scolaire',
    text: 'Discipline, conduite, sanctions, conseils de classe et suivi comportemental des élèves.',
    icon: Shield,
    tone: 'amber',
    span: 'normal',
  },
  {
    title: 'Cantine & Restauration',
    text: 'Menus, inscriptions, présences, stocks, fournisseurs, caisse, vente journalière et bilan annuel.',
    icon: UtensilsCrossed,
    tone: 'emerald',
    span: 'normal',
  },
];

/* ─────────────────────────────────────────────────────────────────────────
 * DONNÉES — refonte : pour qui / constat / bénéfices / étapes / FAQ / marquee
 * ───────────────────────────────────────────────────────────────────────── */
const audiences = [
  {
    icon: School,
    title: 'Maternelles & primaires',
    text: 'Cartes scolaires, communications parents, bulletins illustrés et suivi du cycle d\u2019éveil : le quotidien des petites sections enfin structuré.',
  },
  {
    icon: GraduationCap,
    title: 'Collèges & lycées',
    text: 'Notes, coefficients, conseils de classe, discipline et préparation des examens : la chaîne complète, de la saisie au bulletin signé.',
  },
  {
    icon: Landmark,
    title: 'Groupes & institutions',
    text: 'Multi-établissements, multi-niveaux, consolidation financière et pilotage groupé : une gouvernance unique pour toutes vos écoles.',
  },
];

const painPoints = [
  'Des registres papier et des tableurs dispersés qui freinent chaque décision.',
  'Des finances difficiles à consolider : recouvrement, arriérés, rapports tardifs.',
  'Une communication parents-école fragmentée entre appels, notes papier et groupes informels.',
  'Des bulletins et documents officiels encore produits à la main, en fin de trimestre.',
  'Des données sensibles conservées sans sauvegarde ni traçabilité.',
];

const benefits = [
  {
    icon: Eye,
    title: 'Visibilité totale',
    text: 'Élèves, finances, pédagogie, RH : chaque indicateur clé, à jour, en un coup d\u2019œil.',
  },
  {
    icon: Wallet,
    title: 'Finances maîtrisées',
    text: 'Encaissements tracés, recouvrement suivi, rapports de clôture fiables et instantanés.',
  },
  {
    icon: Users,
    title: 'Équipes déchargées',
    text: 'Fin des tâches répétitives : chaque métier se concentre sur sa vraie mission.',
  },
  {
    icon: HeartHandshake,
    title: 'Parents rassurés',
    text: 'Notes, paiements, absences et communications dans un portail clair et sécurisé.',
  },
];

const processSteps = [
  {
    title: 'Échange & compréhension',
    text: 'Nous écoutons votre établissement : organisation, classes, frais, habitudes de travail. La plateforme est pensée pour vos réalités, pas l\u2019inverse.',
  },
  {
    title: 'Configuration de votre établissement',
    text: 'Classes, matières, grilles de frais, coefficients, comptes utilisateurs : votre espace est préparé par nos équipes, avec vous.',
  },
  {
    title: 'Migration de vos données',
    text: 'Élèves, dossiers, historiques : vos données existantes sont importées proprement, sans double saisie.',
  },
  {
    title: 'Formation de vos équipes',
    text: 'Direction, enseignants, comptables, surveillants : chacun est formé sur son module, avec vos vrais cas.',
  },
  {
    title: 'Lancement officiel',
    text: 'Votre établissement démarre la rentrée avec un cockpit complet : saisies, paiements, bulletins, communication.',
  },
  {
    title: 'Accompagnement continu',
    text: 'Support réactif, évolutions régulières et améliorations guidées par vos retours de terrain.',
  },
];

const marqueeItems = [
  'Gestion des élèves',
  'Finances & recouvrement',
  'Examens & bulletins',
  'Organisation pédagogique',
  'RH & Paie',
  'Helm Connect',
  'Mode hors-ligne',
  'Sites institutionnels',
  'Paiements en ligne',
  'Documents officiels',
];

const faqItems = [
  {
    q: 'Combien de temps faut-il pour déployer Academia Helm ?',
    a: 'Quelques jours pour un établissement standard : configuration des classes, des frais et des matières, import de vos élèves, puis formation de vos équipes. Vous êtes opérationnel dès la rentrée.',
  },
  {
    q: 'Puis-je migrer mes données existantes ?',
    a: 'Oui. Élèves, historiques financiers et dossiers peuvent être importés lors de l\u2019accompagnement initial. Notre équipe s\u2019assure qu\u2019aucune double saisie n\u2019est nécessaire.',
  },
  {
    q: 'Que se passe-t-il en cas de coupure d\u2019internet ?',
    a: 'Academia Helm est offline-first : les saisies continuent localement sur chaque poste, puis se synchronisent automatiquement et en sécurité au retour du réseau.',
  },
  {
    q: 'Mes données sont-elles sécurisées ?',
    a: 'Architecture multi-tenant stricte, rôles et habilitations granulaires, journal d\u2019audit immuable et base PostgreSQL isolée par établissement. Vos données restent souveraines et tracées.',
  },
  {
    q: 'Faut-il une longue formation pour mes équipes ?',
    a: 'Non. Les interfaces sont pensées par métier — direction, enseignants, comptabilité, surveillance. Quelques heures suffisent pour les usages quotidiens de chaque profil.',
  },
  {
    q: 'Les parents doivent-ils installer une application ?',
    a: 'Les parents accèdent à leur portail depuis un simple navigateur, sur n\u2019importe quel téléphone. Une application mobile est également disponible pour un suivi encore plus simple.',
  },
  {
    q: 'Puis-je essayer avant de m\u2019engager ?',
    a: 'Oui. Nous organisons d\u2019abord une démonstration avec vos propres cas d\u2019usage, puis votre établissement est configuré avant toute souscription.',
  },
  {
    q: 'Combien coûte Academia Helm ?',
    a: 'La tarification dépend du nombre d\u2019élèves, avec tous les modules essentiels inclus dans chaque offre. Consultez la grille complète dans la section Tarification ou sur la page dédiée.',
  },
];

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
          // Ne garder que les écoles avec au moins 1 offre active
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

  // En cours de chargement : afficher un bandeau simplifié
  if (isLoading) {
    return (
      <div className="overflow-hidden relative shadow-lg select-none z-[40]">
        <div className="absolute inset-0 bg-[#0b2f73]" />
        <div className="flex items-center gap-3 relative z-10 py-2.5 px-4">
          <div className="flex items-center justify-center w-7 h-7 rounded-full bg-[#f5b335] shadow-md">
            <Megaphone className="h-3.5 w-3.5 text-[#0b2f73]" />
          </div>
          <span className="text-white/70 text-sm font-medium">Chargement des appels d&apos;offres…</span>
        </div>
      </div>
    );
  }

  // Aucune école avec offres : ne pas afficher
  if (schools.length === 0) return null;

  const totalJobs = schools.reduce((sum, s) => sum + s.activeJobsCount, 0);

  // Chaque item = une carte école cliquable + séparateur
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

  // Dupliquer les items pour le défilement continu (2 copies = boucle parfaite)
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
      {/* Fond navy plein (design épuré de la refonte) */}
      <div className="absolute inset-0 bg-[#0b2f73]" />

      {/* En-tête fixe à gauche — caché sur mobile, visible sur md+ */}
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

      {/* Résumé mobile — icône + compteur */}
      <div className="flex md:hidden absolute left-2 top-0 bottom-0 z-20 items-center">
        <div className="flex items-center gap-1.5 bg-[#f5b335] rounded-full px-2 py-0.5">
          <Megaphone className="h-3 w-3 text-[#0b2f73]" />
          <span className="text-[#0b2f73] text-[10px] font-bold">{totalJobs}</span>
        </div>
      </div>

      {/* Zone défilante */}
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
        @keyframes bannerScroll {
          0% { transform: translateX(0); }
          100% { transform: translateX(-50%); }
        }
      `}</style>
    </div>
  );
}

/* ─────────────────────────────────────────────────────────────────────────
 * Bloc en-tête de section (eyebrow + titre + corps) — DRY
 * ───────────────────────────────────────────────────────────────────────── */
function SectionHeading({
  eyebrow,
  title,
  body,
  dark = true,
  align = 'center',
}: {
  eyebrow: string;
  title: string;
  body?: string;
  dark?: boolean;
  align?: 'center' | 'left';
}) {
  const alignCls = align === 'center' ? 'mx-auto text-center' : 'text-left';
  return (
    <motion.div
      variants={staggerContainer}
      initial="hidden"
      whileInView="show"
      viewport={{ once: true, amount: 0.3 }}
      className={`max-w-3xl ${alignCls} mb-12 md:mb-16`}
    >
      <motion.p
        variants={fadeUp}
        className={`lp-eyebrow mb-4 flex items-center gap-2.5 ${align === 'center' ? 'justify-center' : ''} ${
          dark ? 'text-[#f5b335]' : 'text-[#0b2f73]/70'
        }`}
      >
        <span className={`inline-block h-1 w-1 rounded-full ${dark ? 'bg-[#f5b335]' : 'bg-[#0b2f73]/60'}`} />
        {eyebrow}
      </motion.p>
      <motion.h2 variants={fadeUp} className="lp-title">
        <AnimatedHeadline text={title} />
      </motion.h2>
      {body && (
        <motion.p
          variants={fadeUp}
          className={`lp-body mt-5 ${dark ? 'lp-muted-dark' : 'lp-muted-light'} ${align === 'center' ? 'max-w-2xl mx-auto' : 'max-w-xl'}`}
        >
          {body}
        </motion.p>
      )}
    </motion.div>
  );
}

/**
 * ⭐ PERF (chantier GTMetrix — spéc. §1 LCP < 2,5 s) : révélation de marque
 * courte. 600 ms — le temps du logo animé, sans tenir le contenu en otage.
 */
const LANDING_MIN_LOADING_MS = 600;

export default function PremiumLandingPage() {
  const [showContent, setShowContent] = useState(false);
  const [loadingProgress, setLoadingProgress] = useState(0);
  const [isMobile, setIsMobile] = useState(false);
  const [openFaq, setOpenFaq] = useState<number | null>(0);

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
        // Petit délai pour l'animation de 100%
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

  // Afficher le loading screen brièvement (600 ms)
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

  // Liste marquee dupliquée pour la boucle continue (signature référence)
  const marqueeList = [...marqueeItems, ...marqueeItems];

  return (
    <div className="min-h-screen overflow-x-hidden bg-[#f5f6fa] text-[#0f1d3d] [word-break:normal] [overflow-wrap:normal] hyphens-none">
      <Header />

      {/* Espace pour la navbar fixe + petit espacement avant la bande */}
      <div className="h-16 md:h-18" aria-hidden />

      <RecruitmentBanner />

      {/* Barre de progression or (conservée) */}
      <motion.div
        style={{ scaleX: progress }}
        className="fixed top-14 md:top-16 left-0 right-0 h-[3px] bg-gradient-to-r from-[#f5b335] via-[#ffd166] to-[#f5b335] origin-left z-50"
      />

      {/* ═══════════════════════════════════════════════════════════════════ */}
      {/* SECTION 01 — HERO (sombre, centré, grille + halo or — style réf.)   */}
      {/* ═══════════════════════════════════════════════════════════════════ */}
      <section className="lp-section lp-dark lp-grid-dark !pb-0">
        {/* Halo or radial + dégradé bas de section */}
        <div className="absolute inset-0 pointer-events-none">
          <div className="absolute -top-40 left-1/2 -translate-x-1/2 w-[720px] h-[480px] rounded-full bg-[radial-gradient(circle,rgba(245,179,53,0.16),transparent_65%)]" />
          <div className="absolute -bottom-32 -left-32 w-[440px] h-[440px] rounded-full bg-[radial-gradient(circle,rgba(29,79,165,0.35),transparent_70%)]" />
          <div className="absolute inset-x-0 bottom-0 h-40 bg-gradient-to-t from-[#0a1d3f] to-transparent" />
        </div>

        <div className="lp-container relative">
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            animate="show"
            className="max-w-4xl mx-auto text-center pt-6 md:pt-10"
          >
            {/* Eyebrow — chip point doré */}
            <motion.p variants={fadeUp} className="lp-eyebrow text-[#f5b335] flex items-center justify-center gap-2.5 mb-6">
              <span className="relative flex h-2 w-2">
                <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-[#f5b335] opacity-75" />
                <span className="relative inline-flex rounded-full h-2 w-2 bg-[#f5b335]" />
              </span>
              Plateforme de pilotage éducatif nouvelle génération
            </motion.p>

            {/* Titre — Sora serré (signature typographique de la référence) */}
            <motion.h1
              variants={fadeUp}
              className="lp-display font-semibold text-white tracking-[-0.02em] leading-[1.08] text-[clamp(2.1rem,5.2vw,4rem)]"
            >
              <AnimatedHeadline text="Le cockpit digital de votre établissement." />
            </motion.h1>

            <motion.p variants={fadeUp} className="lp-body lp-muted-dark mt-6 max-w-2xl mx-auto">
              Academia Helm unifie toute la gestion scolaire dans une interface claire,
              élégante et robuste. Vous pilotez, vos équipes exécutent, l&apos;institution progresse.
            </motion.p>

            {/* CTA pilule + flèche glissante (signature référence) */}
            <motion.div variants={fadeUp} className="mt-9 flex flex-col sm:flex-row gap-4 justify-center">
              <Link href="/signup" className="lp-btn lp-btn-gold">
                Démarrer maintenant
                <ArrowRight className="lp-btn-arrow w-4 h-4" />
              </Link>
              <Link href="/portal" className="lp-btn lp-btn-ghost-dark">
                <DoorOpen className="w-4 h-4" />
                Accéder au portail
              </Link>
            </motion.div>

            {/* Confiance : puces séparées par des points (comme la réf.) */}
            <motion.div
              variants={fadeUp}
              className="mt-7 flex flex-wrap items-center justify-center gap-x-5 gap-y-2 lp-eyebrow !tracking-[0.14em] text-[#8fa5cf]"
            >
              <span>Web · Mobile · Desktop</span>
              <span className="h-1 w-1 rounded-full bg-[#f5b335]/70" aria-hidden />
              <span>Mode hors-ligne</span>
              <span className="h-1 w-1 rounded-full bg-[#f5b335]/70" aria-hidden />
              <span>Support réactif</span>
            </motion.div>

            {/* Note 4,9/5 — étoiles (comme la référence) */}
            <motion.div variants={fadeUp} className="mt-5 flex items-center justify-center gap-2.5">
              <span className="flex gap-0.5" aria-hidden>
                {Array.from({ length: 5 }).map((_, i) => (
                  <Star key={i} className="w-4 h-4 fill-[#f5b335] text-[#f5b335]" />
                ))}
              </span>
              <span className="text-sm font-semibold text-white">4,9/5</span>
              <span className="text-sm lp-muted-dark">— avis des établissements</span>
            </motion.div>
          </motion.div>

          {/* Carte vidéo — bord fin + barre KPI « verre glacé » (carte-ice) */}
          <motion.div
            initial={{ opacity: 0, y: 32 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.7, ease: [0.22, 1, 0.36, 1], delay: 0.35 }}
            className="relative max-w-4xl mx-auto mt-12 md:mt-16 pb-14 md:pb-20"
          >
            <div className="rounded-2xl border border-white/12 bg-[#0d2853] overflow-hidden shadow-[0_40px_90px_-40px_rgba(0,0,0,0.7)]">
              <video
                className="w-full aspect-video object-cover bg-[#071d49]"
                controls
                preload="none"
                playsInline
                poster="/images/Miniature Présentation Academia Hub.webp"
              >
                <source src="/videos/academia-hub-presentation.mp4" type="video/mp4" />
                Votre navigateur ne supporte pas la lecture video.
              </video>

              {/* Barre KPI verre glacé — signature « carte-ice-bas » de la réf. */}
              <div className="lp-ice flex flex-col sm:flex-row items-stretch sm:items-center justify-between gap-3 px-5 py-4">
                <div className="flex items-center gap-3">
                  <div className="lp-icon-chip !w-9 !h-9 !rounded-lg bg-[#0b2f73]/10 text-[#0b2f73]">
                    <Gauge className="w-[18px] h-[18px]" />
                  </div>
                  <div>
                    <p className="text-[11px] uppercase tracking-wider font-semibold text-[#0b2f73]/60">Taux de recouvrement</p>
                    <p className="lp-display text-lg font-bold text-[#0b2f73] leading-tight">+12%</p>
                  </div>
                </div>
                <div className="hidden sm:block w-px self-stretch bg-[#0b2f73]/12" aria-hidden />
                <div className="flex items-center gap-3">
                  <div className="lp-icon-chip !w-9 !h-9 !rounded-lg bg-[#0b2f73]/10 text-[#0b2f73]">
                    <Users className="w-[18px] h-[18px]" />
                  </div>
                  <div>
                    <p className="text-[11px] uppercase tracking-wider font-semibold text-[#0b2f73]/60">Absentéisme</p>
                    <p className="lp-display text-lg font-bold text-[#0b2f73] leading-tight">-8%</p>
                  </div>
                </div>
                <div className="hidden sm:block w-px self-stretch bg-[#0b2f73]/12" aria-hidden />
                <p className="text-[13px] font-medium text-[#0f1d3d]/70 leading-snug sm:max-w-[190px]">
                  Une seule interface pour piloter toute l&apos;institution.
                </p>
              </div>
            </div>
          </motion.div>
        </div>
      </section>

      {/* ═══════════════════════════════════════════════════════════════════ */}
      {/* SECTION 02 — POUR QUI (clair, 3 cartes — structure « pour qui » réf.) */}
      {/* ═══════════════════════════════════════════════════════════════════ */}
      <section className="lp-section lp-light lp-grid-light">
        <div className="lp-container relative">
          <SectionHeading
            dark={false}
            eyebrow="Pour qui concevons-nous Academia Helm"
            title="Des établissements qui veulent piloter leur croissance."
            body="Pensée pour les écoles exigeantes de la maternelle au secondaire, du seul établissement au groupe scolaire multi-sites."
          />

          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.2 }}
            className="grid grid-cols-1 md:grid-cols-3 gap-5"
          >
            {audiences.map((a) => (
              <motion.article key={a.title} variants={fadeUp} className="lp-card-light p-6 sm:p-7">
                <div className="lp-icon-chip bg-[#0b2f73]/8 text-[#0b2f73] mb-5">
                  <a.icon className="w-5 h-5" strokeWidth={2.1} />
                </div>
                <h3 className="lp-card-title text-[#0f1d3d]">{a.title}</h3>
                <p className="lp-muted-light mt-2.5 text-sm leading-relaxed">{a.text}</p>
              </motion.article>
            ))}
          </motion.div>
        </div>
      </section>

      {/* ═══════════════════════════════════════════════════════════════════ */}
      {/* SECTION 03 — LE CONSTAT (sombre, points de douleur ✗ — style réf.)   */}
      {/* ═══════════════════════════════════════════════════════════════════ */}
      <section className="lp-section lp-navy lp-grid-dark">
        <div className="lp-container relative">
          <div className="grid grid-cols-1 lg:grid-cols-2 gap-12 lg:gap-16 items-start">
            <motion.div
              variants={staggerContainer}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.3 }}
            >
              <motion.p variants={fadeUp} className="lp-eyebrow text-[#f5b335] mb-4">
                Votre établissement mérite mieux
              </motion.p>
              <motion.h2 variants={fadeUp} className="lp-title text-white">
                <AnimatedHeadline text="Gérez-vous encore votre école avec des tableurs et des cahiers ?" />
              </motion.h2>
              <motion.p variants={fadeUp} className="lp-body lp-muted-dark mt-6">
                Vos équipes, vos élèves et vos parents méritent mieux que des informations
                dispersées. Sans un système unique, chaque décision prend trop de temps,
                chaque rapport mobilise trop de monde, et la confiance des familles se
                joue sur des détails.
              </motion.p>
              <motion.p variants={fadeUp} className="lp-body text-white font-semibold mt-6">
                Votre établissement mérite une gouvernance à la hauteur de ses ambitions.
              </motion.p>
              <motion.div variants={fadeUp} className="mt-8">
                <Link href="/signup" className="lp-btn lp-btn-gold">
                  Construire mon cockpit digital
                  <ArrowRight className="lp-btn-arrow w-4 h-4" />
                </Link>
              </motion.div>
            </motion.div>

            {/* Points de douleur — icônes ✗ comme la référence */}
            <motion.ul
              variants={staggerContainer}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.2 }}
              className="space-y-4"
            >
              {painPoints.map((pain) => (
                <motion.li
                  key={pain}
                  variants={fadeUp}
                  className="lp-card-dark lp-card-static flex items-start gap-4 px-5 py-4"
                >
                  <CircleX className="w-5 h-5 text-[#f8b4b4] shrink-0 mt-0.5" strokeWidth={2} />
                  <span className="text-[15px] leading-relaxed text-[#dce6f8]">{pain}</span>
                </motion.li>
              ))}
            </motion.ul>
          </div>
        </div>
      </section>

      {/* ═══════════════════════════════════════════════════════════════════ */}
      {/* SECTION 04 — IMAGINEZ (clair, 4 bénéfices — structure « imaginez »)  */}
      {/* ═══════════════════════════════════════════════════════════════════ */}
      <section className="lp-section lp-light lp-grid-light">
        <div className="lp-container relative">
          <SectionHeading
            dark={false}
            eyebrow="Et si tout devenait plus simple ?"
            title="Imaginez une direction qui voit tout, comprend tout et décide vite."
            body="Voilà ce qu&apos;un système unique, pensé par métier, rend possible au quotidien."
          />

          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.2 }}
            className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-5"
          >
            {benefits.map((b) => (
              <motion.article key={b.title} variants={fadeUp} className="lp-card-light p-6">
                <div className="lp-icon-chip bg-[#f5b335]/15 text-[#a67410] mb-5">
                  <b.icon className="w-5 h-5" strokeWidth={2.1} />
                </div>
                <h3 className="lp-card-title text-[#0f1d3d] !text-[1.1rem]">{b.title}</h3>
                <p className="lp-muted-light mt-2.5 text-sm leading-relaxed">{b.text}</p>
              </motion.article>
            ))}
          </motion.div>

          {/* Bandeau preuves / trust */}
          <motion.div
            variants={fadeUp}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true }}
            className="mt-12 md:mt-16 flex flex-col sm:flex-row items-center justify-center gap-6 sm:gap-12 text-center"
          >
            {[
              { icon: Gauge, label: 'Performance', value: 'Optimisée' },
              { icon: Lock, label: 'Sécurité', value: 'Niveau entreprise' },
              { icon: Sparkles, label: 'Expérience', value: 'Premium' },
            ].map((p) => (
              <div key={p.label} className="flex items-center gap-3">
                <div className="lp-icon-chip !w-10 !h-10 bg-[#0b2f73]/8 text-[#0b2f73]">
                  <p.icon className="w-5 h-5" />
                </div>
                <div className="text-left">
                  <p className="text-[11px] lp-muted-light uppercase tracking-wider">{p.label}</p>
                  <p className="text-sm font-bold text-[#0b2f73]">{p.value}</p>
                </div>
              </div>
            ))}
          </motion.div>
        </div>
      </section>

      {/* ═══════════════════════════════════════════════════════════════════ */}
      {/* SECTION 05 — MODULES (sombre, bento — cartes bordées style réf.)     */}
      {/* ═══════════════════════════════════════════════════════════════════ */}
      <section className="lp-section lp-dark lp-grid-dark">
        <div className="lp-container relative">
          {/* En-tête gauche + lien flèche (comme « Découvrir Ma Méthode → ») */}
          <div className="flex flex-col md:flex-row md:items-end md:justify-between gap-6 mb-12 md:mb-16">
            <motion.div
              variants={staggerContainer}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.3 }}
              className="max-w-2xl"
            >
              <motion.p variants={fadeUp} className="lp-eyebrow text-[#f5b335] mb-4">
                Des solutions adaptées à vos objectifs
              </motion.p>
              <motion.h2 variants={fadeUp} className="lp-title text-white">
                <AnimatedHeadline text="Une suite complète pour piloter toute l'institution." delay={0.03} />
              </motion.h2>
              <motion.p variants={fadeUp} className="lp-body lp-muted-dark mt-5">
                Six modules essentiels couvrant le cœur du pilotage éducatif — scolarité,
                finances, pédagogie, RH et communication. Et bien plus encore à découvrir.
              </motion.p>
            </motion.div>

            <motion.div variants={fadeUp} className="shrink-0">
              <Link href="/modules" className="lp-link text-[#f5b335]">
                Découvrir les 9 modules
                <ArrowRight className="w-4 h-4" />
              </Link>
            </motion.div>
          </div>

          {/* Bento grid — 4 colonnes lg, layout asymétrique conservé */}
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.15 }}
            className="grid grid-cols-2 lg:grid-cols-4 gap-4 auto-rows-[minmax(160px,auto)]"
          >
            {modules.map((module) => {
              const tones = moduleToneClasses[module.tone];
              const colSpan =
                module.span === 'wide' ? 'col-span-2 lg:col-span-2' : 'col-span-1';
              const rowSpan =
                module.span === 'tall' ? 'row-span-2' : 'row-span-1';

              return (
                <motion.article
                  key={module.title}
                  variants={fadeUp}
                  className={`group lp-card-dark relative ${colSpan} ${rowSpan} p-5 md:p-6 flex flex-col`}
                >
                  {/* Pastille icône translucide (style référence) */}
                  <div className={`lp-icon-chip ${tones.bg} ${tones.ring} ring-1 mb-4`}>
                    <module.icon className="w-5 h-5" strokeWidth={2.1} />
                  </div>

                  <h3 className="lp-display text-base md:text-[17px] font-semibold text-white leading-tight tracking-[-0.01em]">
                    {module.title}
                  </h3>

                  <p className="lp-muted-dark mt-2 text-sm leading-relaxed flex-1">
                    {module.text}
                  </p>

                  {/* Lien « Explorer » révélé au survol (comme la référence) */}
                  <div className="mt-4 flex items-center gap-1.5 text-xs font-semibold text-[#f5b335] opacity-0 group-hover:opacity-100 transition-opacity duration-300">
                    Explorer
                    <ArrowRight className="w-3.5 h-3.5 transition-transform group-hover:translate-x-1" />
                  </div>

                  {/* Badge « Cœur » pour les modules featured */}
                  {module.featured && (
                    <span className="lp-eyebrow !text-[9px] absolute top-4 right-4 inline-flex items-center gap-1 rounded-full border border-[#f5b335]/35 bg-[#f5b335]/12 px-2 py-0.5 text-[#f5b335]">
                      Cœur
                    </span>
                  )}
                </motion.article>
              );
            })}
          </motion.div>

          {/* Note bas — modules complémentaires */}
          <motion.p
            variants={fadeUp}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true }}
            className="mt-10 text-center lp-muted-dark text-sm"
          >
            + 7 modules complémentaires à découvrir : Transport, Cantine, Infirmerie,
            Bibliothèque, Laboratoire, Boutique, EduCast ·
            <span className="text-[#f5b335] font-semibold"> Tarification dynamique</span> adaptée à la taille de votre établissement
          </motion.p>
        </div>
      </section>

      {/* ═══════════════════════════════════════════════════════════════════ */}
      {/* BANDE MARQUEE DORÉE (signature de la référence)                      */}
      {/* ═══════════════════════════════════════════════════════════════════ */}
      <div className="lp-marquee" aria-hidden>
        <div className="lp-marquee-track">
          {marqueeList.map((item, i) => (
            <span key={`${item}-${i}`} className="lp-marquee-item">
              {item}
              <span className="text-[0.55em] opacity-60">•</span>
            </span>
          ))}
        </div>
      </div>

      {/* ═══════════════════════════════════════════════════════════════════ */}
      {/* SECTION 06 — MÉTHODE (clair, étapes numérotées 01-06 — style réf.)   */}
      {/* ═══════════════════════════════════════════════════════════════════ */}
      <section className="lp-section lp-light lp-grid-light">
        <div className="lp-container relative">
          <div className="grid grid-cols-1 lg:grid-cols-[1fr_1.35fr] gap-12 lg:gap-16 items-start">
            {/* Colonne titre — collante (comme la référence) */}
            <motion.div
              variants={staggerContainer}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.3 }}
              className="lg:sticky lg:top-28"
            >
              <motion.p variants={fadeUp} className="lp-eyebrow text-[#0b2f73]/70 mb-4">
                Comment nous travaillons
              </motion.p>
              <motion.h2 variants={fadeUp} className="lp-title text-[#0f1d3d]">
                <AnimatedHeadline text="De la prise de contact au pilotage quotidien." />
              </motion.h2>
              <motion.p variants={fadeUp} className="lp-body lp-muted-light mt-5">
                Nous ne livrons pas un logiciel et ne repartons pas. Nous configurons
                votre établissement, formons vos équipes et restons à vos côtés.
              </motion.p>
              <motion.div variants={fadeUp} className="mt-8 flex flex-col sm:flex-row gap-4">
                <Link href="/signup" className="lp-btn lp-btn-navy">
                  Démarrer un échange
                  <ArrowRight className="lp-btn-arrow w-4 h-4" />
                </Link>
                <Link href="/modules" className="lp-btn lp-btn-ghost-light">
                  Voir les modules
                </Link>
              </motion.div>
            </motion.div>

            {/* Étapes numérotées — grands 01, 02, 03 (signature référence) */}
            <motion.ol
              variants={staggerContainer}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.1 }}
              className="space-y-4"
            >
              {processSteps.map((step, idx) => (
                <motion.li
                  key={step.title}
                  variants={fadeUp}
                  className="lp-card-light flex gap-5 sm:gap-7 p-6"
                >
                  <span className="lp-step-number text-[#0b2f73]/12 select-none leading-none pt-1">
                    {String(idx + 1).padStart(2, '0')}
                  </span>
                  <div className="min-w-0">
                    <h3 className="lp-card-title text-[#0f1d3d] !text-[1.15rem]">{step.title}</h3>
                    <p className="lp-muted-light mt-2 text-[15px] leading-relaxed">{step.text}</p>
                  </div>
                </motion.li>
              ))}
            </motion.ol>
          </div>
        </div>
      </section>

      {/* ═══════════════════════════════════════════════════════════════════ */}
      {/* SECTION 07 — TARIFICATION (sombre, 4 plans — cartes bordées réf.)    */}
      {/* ═══════════════════════════════════════════════════════════════════ */}
      <section id="tarification" className="lp-section lp-navy lp-grid-dark">
        <div className="lp-container relative">
          <div className="absolute top-0 left-1/2 -translate-x-1/2 w-[620px] h-[380px] rounded-full bg-[radial-gradient(circle,rgba(245,179,53,0.14),transparent_70%)] pointer-events-none" />

          <SectionHeading
            eyebrow="Tarification transparente"
            title="Une offre claire, évolutive et institutionnelle."
            body="Tous les modules essentiels sont inclus. Vous choisissez selon la taille de votre établissement, puis vous activez les options dont vous avez besoin — sans surprise, sans frais cachés."
          />

          {/* Grille 4 plans — carte Helm Croissance mise en avant (or) */}
          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.2 }}
            className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-5 items-stretch"
          >
            {[
              {
                name: 'Helm Essentiel',
                badge: '1 – 50 élèves',
                tagline: 'Pour démarrer',
                desc: 'Tous les modules inclus : élèves, finances, examens, pédagogie, RH, Helm Connect. Idéal pour les petites structures.',
                featured: false,
                features: ['21 modules métier + 6 complémentaires', 'Web + Desktop + Mobile', 'Offline-first', 'SARA, ATLAS (IA)', 'Support Email (48h)'],
              },
              {
                name: 'Helm Croissance',
                badge: '51 – 150 élèves',
                tagline: 'Pour croître',
                desc: 'Tous les modules + support prioritaire WhatsApp. Pour les établissements en croissance qui veulent aller plus vite.',
                featured: true,
                features: ['Tous les modules inclus', 'Helm Connect inclus', 'Support Email + WhatsApp (24h)', 'Paiements en ligne (FedaPay)', 'Multi-caisses', 'Multi-niveaux'],
              },
              {
                name: 'Helm Performance',
                badge: '151 – 400 élèves',
                tagline: 'Pour performer',
                desc: 'Tous les modules + support téléphonique. Pour les établissements établis qui visent l\'excellence opérationnelle.',
                featured: false,
                features: ['Tous les modules inclus', 'Support WhatsApp + téléphone (4h)', 'Personnalisation de marque', 'Site institutionnel', 'Tous les add-ons activables'],
              },
              {
                name: 'Helm Institution',
                badge: '401 élèves et +',
                tagline: 'Pour les grands groupes',
                desc: 'Tous les modules + accompagnement dédié. Pour les grandes institutions et groupes scolaires multi-établissements.',
                featured: false,
                features: ['Tous les modules inclus', 'Account manager dédié', 'Groupe scolaire multi-écoles', 'SLA sur-mesure', 'Accompagnement sur site'],
              },
            ].map((plan) => (
              <motion.div
                key={plan.name}
                variants={fadeUp}
                className={`relative rounded-2xl p-6 md:p-7 flex flex-col transition-all duration-300 ${
                  plan.featured
                    ? 'border-[1.5px] border-[#f5b335]/60 bg-[#0d2853] shadow-[0_30px_80px_-30px_rgba(245,179,53,0.4)] lg:-my-3'
                    : 'lp-card-dark lp-card-static'
                }`}
              >
                {/* Badge « Recommandé » — au-dessus de la carte (extérieur) */}
                {plan.featured && (
                  <div className="absolute top-0 left-1/2 -translate-x-1/2 -translate-y-1/2 z-10">
                    <span className="lp-eyebrow !text-[10px] inline-flex items-center gap-1.5 rounded-full bg-[#f5b335] px-4 py-1.5 text-[#0b2f73] shadow-lg whitespace-nowrap">
                      <Sparkles className="w-3 h-3" />
                      Recommandé
                    </span>
                  </div>
                )}

                {/* Badge taille + tagline */}
                <div className="flex items-center justify-between mb-4 mt-2">
                  <span
                    className={`lp-eyebrow !text-[9.5px] inline-flex rounded-full px-3 py-1 ${
                      plan.featured
                        ? 'bg-[#0b2f73] text-[#f5b335]'
                        : 'bg-white/10 text-[#dce6f8] border border-white/15'
                    }`}
                  >
                    {plan.badge}
                  </span>
                  <span className={`text-xs font-semibold ${plan.featured ? 'text-[#f5b335]' : 'lp-muted-dark'}`}>
                    {plan.tagline}
                  </span>
                </div>

                {/* Nom du plan — Sora (style référence) */}
                <h3 className={`lp-display text-2xl font-semibold tracking-[-0.015em] ${plan.featured ? 'text-[#f5b335]' : 'text-white'}`}>
                  {plan.name}
                </h3>

                <p className="lp-muted-dark mt-3 text-sm leading-relaxed min-h-[60px]">
                  {plan.desc}
                </p>

                {/* Liste features */}
                <ul className="mt-5 space-y-2.5 flex-1">
                  {plan.features.map((f) => (
                    <li key={f} className="flex items-start gap-2.5 text-sm text-[#dce6f8]">
                      <span
                        className={`mt-0.5 inline-flex shrink-0 w-4 h-4 items-center justify-center rounded-full ${
                          plan.featured ? 'bg-[#f5b335]/20 text-[#f5b335]' : 'bg-white/10 text-[#9db9f0]'
                        }`}
                      >
                        <svg viewBox="0 0 16 16" className="w-2.5 h-2.5" fill="currentColor" aria-hidden>
                          <path d="M13.78 4.22a.75.75 0 0 1 0 1.06l-7.5 7.5a.75.75 0 0 1-1.06 0l-3.5-3.5a.75.75 0 0 1 1.06-1.06l2.97 2.97 6.97-6.97a.75.75 0 0 1 1.06 0Z"/>
                        </svg>
                      </span>
                      <span>{f}</span>
                    </li>
                  ))}
                </ul>

                {/* CTA */}
                <div className="mt-6">
                  <Link
                    href="/pricing"
                    className={`w-full inline-flex items-center justify-center rounded-full px-5 py-3 font-semibold text-sm transition-colors min-h-[44px] ${
                      plan.featured
                        ? 'bg-[#f5b335] text-[#0b2f73] hover:bg-[#f7c359]'
                        : 'border border-white/25 text-white hover:bg-white/8 hover:border-white/45'
                    }`}
                  >
                    Choisir {plan.name}
                  </Link>
                </div>
              </motion.div>
            ))}
          </motion.div>

          {/* CTA secondaire + rassurance */}
          <motion.div
            variants={fadeUp}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true }}
            className="mt-14 md:mt-16 flex flex-col items-center gap-5 text-center"
          >
            <Link href="/pricing" className="lp-btn lp-btn-gold">
              Voir la grille complète
              <ArrowRight className="lp-btn-arrow w-4 h-4" />
            </Link>

            <div className="flex flex-wrap items-center justify-center gap-x-6 gap-y-2 text-xs lp-muted-dark">
              <span className="inline-flex items-center gap-1.5">
                <ShieldCheck className="w-3.5 h-3.5 text-[#f5b335]" />
                Sans engagement caché
              </span>
              <span className="inline-flex items-center gap-1.5">
                <Wallet className="w-3.5 h-3.5 text-[#f5b335]" />
                Paiement Mobile Money &amp; carte
              </span>
              <span className="inline-flex items-center gap-1.5">
                <Sparkles className="w-3.5 h-3.5 text-[#f5b335]" />
                Souscription initiale + abonnement évolutif
              </span>
            </div>
          </motion.div>
        </div>
      </section>

      {/* Avis vérifiés (composant conservé — fond clair, alternance respectée) */}
      <ReviewsSection />

      {/* ═══════════════════════════════════════════════════════════════════ */}
      {/* SECTION 08 — FAQ (sombre, accordéon +/− — signature référence)       */}
      {/* ═══════════════════════════════════════════════════════════════════ */}
      <section className="lp-section lp-dark lp-grid-dark">
        <div className="lp-container relative">
          <div className="grid grid-cols-1 lg:grid-cols-[1fr_1.4fr] gap-12 lg:gap-16 items-start">
            {/* Colonne titre + CTA (comme la référence) */}
            <motion.div
              variants={staggerContainer}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.3 }}
              className="lg:sticky lg:top-28"
            >
              <motion.p variants={fadeUp} className="lp-eyebrow text-[#f5b335] mb-4">
                Questions fréquentes
              </motion.p>
              <motion.h2 variants={fadeUp} className="lp-title text-white">
                <AnimatedHeadline text="Les réponses aux questions que l'on nous pose le plus souvent." />
              </motion.h2>
              <motion.p variants={fadeUp} className="lp-body lp-muted-dark mt-5">
                Une question spécifique ? Notre équipe vous répond rapidement.
              </motion.p>
              <motion.div variants={fadeUp} className="mt-8">
                <Link href="/contact" className="lp-btn lp-btn-gold">
                  Poser ma question
                  <ArrowRight className="lp-btn-arrow w-4 h-4" />
                </Link>
                <p className="lp-muted-dark text-xs mt-4">
                  Réponse sous 24 h ouvrées · Devis gratuit · Sans engagement
                </p>
              </motion.div>
            </motion.div>

            {/* Accordéon — cartes bordées, + pivotant en × (comme la réf.) */}
            <motion.div
              variants={staggerContainer}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.1 }}
              className="space-y-3"
            >
              {faqItems.map((item, idx) => {
                const isOpen = openFaq === idx;
                return (
                  <motion.div key={item.q} variants={fadeUp} className="lp-faq-item" data-open={isOpen}>
                    <button
                      type="button"
                      onClick={() => setOpenFaq(isOpen ? null : idx)}
                      aria-expanded={isOpen}
                      className="w-full flex items-center justify-between gap-4 px-5 py-4 text-left"
                    >
                      <span className="lp-display text-[15px] sm:text-base font-semibold text-white leading-snug">
                        {item.q}
                      </span>
                      <Plus className="lp-faq-icon w-4 h-4 text-[#f5b335] shrink-0" strokeWidth={2.5} />
                    </button>
                    <div
                      className="grid transition-[grid-template-rows] duration-500 ease-[cubic-bezier(0.22,1,0.36,1)]"
                      style={{ gridTemplateRows: isOpen ? '1fr' : '0fr' }}
                    >
                      <div className="overflow-hidden">
                        <p className="px-5 pb-5 text-sm leading-relaxed lp-muted-dark">
                          {item.a}
                        </p>
                      </div>
                    </div>
                  </motion.div>
                );
              })}
            </motion.div>
          </div>
        </div>
      </section>

      {/* ═══════════════════════════════════════════════════════════════════ */}
      {/* SECTION 09 — CTA FINAL (bande or/crème — alternance des couleurs)    */}
      {/* ═══════════════════════════════════════════════════════════════════ */}
      <section className="lp-section bg-gradient-to-br from-[#fff7e6] via-[#fdf1c9] to-[#fbe8a9] text-[#0f1d3d]">
        <div className="lp-container relative">
          {/* Motif grille léger nav */}
          <div className="absolute inset-0 lp-grid-light opacity-60 pointer-events-none" />

          <motion.div
            variants={staggerContainer}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.4 }}
            className="relative max-w-3xl mx-auto text-center"
          >
            <motion.p variants={fadeUp} className="lp-eyebrow text-[#0b2f73]/70 mb-5">
              Il est temps de donner une nouvelle dimension à votre établissement
            </motion.p>
            <motion.h2 variants={fadeUp} className="lp-title text-[#0b2f73]">
              <AnimatedHeadline text="Votre école mérite un cockpit à la hauteur de ses ambitions. Et cela peut commencer aujourd'hui." delay={0.02} />
            </motion.h2>
            <motion.p variants={fadeUp} className="lp-body lp-muted-light mt-6">
              Équipez votre établissement d&apos;un système fiable, élégant et prêt
              pour la croissance — sans bouleverser vos équipes.
            </motion.p>

            <motion.div variants={fadeUp} className="mt-9 flex flex-col sm:flex-row gap-4 justify-center">
              <Link href="/signup" className="lp-btn lp-btn-navy">
                Créer mon établissement
                <ArrowRight className="lp-btn-arrow w-4 h-4" />
              </Link>
              <Link href="/portal" className="lp-btn lp-btn-ghost-light">
                <DoorOpen className="w-4 h-4" />
                Accéder à un portail
              </Link>
            </motion.div>

            <motion.div
              variants={fadeUp}
              className="mt-7 flex flex-wrap items-center justify-center gap-x-5 gap-y-2 lp-eyebrow !tracking-[0.14em] text-[#0b2f73]/60"
            >
              <span>Sans engagement</span>
              <span className="h-1 w-1 rounded-full bg-[#0b2f73]/50" aria-hidden />
              <span>Accompagnement inclus</span>
              <span className="h-1 w-1 rounded-full bg-[#0b2f73]/50" aria-hidden />
              <span>Support réactif</span>
            </motion.div>
          </motion.div>
        </div>
      </section>

      {/* CTA mobile collant (conservé, restylé sobre) */}
      <div
        id="hero-cta-sticky"
        className="fixed bottom-4 left-1/2 -translate-x-1/2 z-40 md:hidden w-[calc(100%-2rem)] max-w-md"
      >
        <motion.div
          initial={{ y: 20, opacity: 0 }}
          animate={{ y: 0, opacity: 1 }}
          transition={{ duration: 0.45, ease: 'easeOut' }}
          className="bg-[#0a1d3f]/95 backdrop-blur-md border border-[#f5b335]/30 rounded-2xl p-2 shadow-2xl"
        >
          <Link
            href="/signup"
            className="w-full inline-flex items-center justify-center rounded-full bg-[#f5b335] px-5 py-3 font-bold text-[#0b2f73] min-h-[48px]"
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
