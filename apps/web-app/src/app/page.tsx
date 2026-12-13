/**
 * Page d'accueil (Landing Page)
 * 
 * Landing page unique, longue, premium et orientée conversion
 * Toutes les sections sur une seule page (scroll vertical)
 */

import { Metadata } from 'next';
import PremiumLandingPage from '@/components/public/PremiumLandingPage';
import StructuredData from '@/components/public/StructuredData';
import { PWAInstallPrompt } from '@/components/pwa/PWAInstallPrompt';
import { getPublicPlatformStats } from '@/lib/api/public-stats-server';
import {
  buildAbsoluteOGImageUrl,
  detectRequestHostname,
  isMainDomain,
} from '@/lib/seo';
import { buildHreflangLanguages } from '@/lib/seo/locales';

/**
 * generateMetadata — utilise la détection dynamique du hostname pour
 * construire des URLs OG absolues et accessibles aux crawlers sociaux.
 *
 * Avant : la page utilisait getPublicSiteUrl() qui retournait https://academiahelm.com
 * (redirige 307 → www), causant l'échec de l'image OG sur WhatsApp/Facebook/Twitter.
 * Maintenant : détecte le hostname réel et normalise vers www.academiahelm.com.
 */
export async function generateMetadata(): Promise<Metadata> {
  const hostname = await detectRequestHostname();
  const mainDomain = isMainDomain(hostname);

  // URL canonique : toujours www.academiahelm.com pour le domaine principal
  const canonicalUrl = mainDomain
    ? 'https://www.academiahelm.com'
    : `https://${hostname.split(':')[0]}`;

  const ogImageAbsolute = buildAbsoluteOGImageUrl(hostname);

  const title = 'Academia Helm - Plateforme de pilotage éducatif | YEHI OR Tech';
  const description =
    'Academia Helm par YEHI OR Tech — La plateforme de pilotage éducatif nouvelle génération. ERP scolaire complet : RH, paie, pédagogie, finances, examens, communication. Basée à Parakou, Bénin. Prenez le gouvernail de votre institution.';

  return {
    title,
    description,
    robots: {
      index: true,
      follow: true,
      googleBot: {
        index: true,
        follow: true,
        'max-image-preview': 'large',
        'max-snippet': -1,
        'max-video-preview': -1,
      },
    },
    keywords: [
      'Academia Helm',
      'YEHI OR Tech',
      'plateforme de pilotage éducatif',
      'logiciel école',
      'logiciel gestion école',
      'ERP scolaire',
      'plateforme éducation',
      'gestion établissement scolaire',
      'ORION IA éducation',
      'gestion scolaire Bénin',
      'gestion scolaire Parakou',
      "gestion scolaire Afrique de l'Ouest",
      'logiciel école Afrique',
      'RH éducation',
      'paie enseignants',
      'pédagogie numérique',
      'examens et notes',
      'communication école parents',
    ],
    openGraph: {
      title,
      description,
      url: canonicalUrl,
      siteName: 'Academia Helm',
      images: [
        {
          url: ogImageAbsolute,
          width: 1200,
          height: 630,
          alt: title,
          type: 'image/jpeg',
        },
      ],
      locale: 'fr_FR',
      type: 'website',
    },
    twitter: {
      card: 'summary_large_image',
      title,
      description,
      images: [ogImageAbsolute],
    },
    alternates: {
      canonical: canonicalUrl,
      languages: buildHreflangLanguages(canonicalUrl, ''),
    },
  };
}

// Fetch SSR LIMITÉ aux stats du hero via getPublicPlatformStats() : timeout
// court (3,5 s), micro-cache 60 s et retour gracieux (null) — jamais de
// blocage du rendu si l'API est down. Les autres données (avis…) restent
// chargées côté client.
// ✅ Prerendering: static page with ISR (revalidate every 5 minutes — aligné
// sur le cache Redis 5 min du backend pour les stats du hero, cf.
// getPublicPlatformStats : chiffres servus depuis le HTML statique, jamais
// plus vieux que 5 minutes).
export const revalidate = 300; // ISR — regenerate every 5 minutes
export const dynamic = 'force-static'; // Force static generation

export default async function HomePage() {
  // ⚡ PERF hero : statistiques pré-chargées côté serveur — les chiffres
  // (élèves impactés, écoles partenaires, années d'expérience) arrivent dans
  // le HTML initial et s'affichent instantanément, sans squelette ni attente
  // réseau. En cas d'indisponibilité du backend, null est transmis et le
  // composant resynchronise discrètement côté client.
  const initialStats = await getPublicPlatformStats();

  return (
    <>
      <StructuredData platformReviews={[]} />
      <PremiumLandingPage initialStats={initialStats} />
      {/* ⭐ PWA — bannière d'installation du site Academia Helm
          (PC : Chrome/Edge ; mobile : Android + iOS instructions) */}
      <PWAInstallPrompt appName="Academia Helm" />
    </>
  );
}
