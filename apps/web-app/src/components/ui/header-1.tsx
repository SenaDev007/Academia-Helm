'use client';
import React, { useState, useEffect, useRef } from 'react';
import Link from 'next/link';
import { createPortal } from 'react-dom';
import { cn } from '@/lib/utils';
import { MenuToggleIcon } from '@/components/ui/menu-toggle-icon';
import { useScroll } from '@/components/ui/use-scroll';
import LogoCircle from '@/components/ui/LogoCircle';
import { DoorOpen, ArrowRight } from 'lucide-react';

// ── Keyframe injectée pour la pulsation dorée du bouton portail ──
if (typeof document !== 'undefined' && !document.getElementById('portal-pulse-style')) {
  const style = document.createElement('style');
  style.id = 'portal-pulse-style';
  style.textContent = `
    @keyframes portalPulse {
      0%, 100% {
        box-shadow: 0 0 0 0 rgba(245, 179, 53, 0.5);
      }
      50% {
        box-shadow: 0 0 12px 4px rgba(245, 179, 53, 0.35);
      }
    }
    @keyframes portalIconGlow {
      0%, 100% {
        filter: drop-shadow(0 0 2px rgba(245, 179, 53, 0.3));
      }
      50% {
        filter: drop-shadow(0 0 8px rgba(245, 179, 53, 0.7));
      }
    }
  `;
  document.head.appendChild(style);
}

/**
 * Header Academia Helm — refonte 2026-12 (refonte landing) :
 *
 * Design minimal premium inspiré de la référence fournie par le promoteur :
 * fond navy profond, liens texte sobres avec soulignement doré animé au
 * survol / actif, CTA pilule dorée, fine bordure basse.
 *
 * ⭐ TOUS LES BOUTONS D'ORIGINE SONT CONSERVÉS :
 *   - Liens de navigation (Accueil, Modules, Tarification, Recrutement,
 *     Academia Federis, Communauté, Contact) ;
 *   - Bouton portail (icône DoorOpen pulsée) / Retour à l'application
 *     (ArrowRaright selon détection ?from_app=true) ;
 *   - Menu mobile complet (overlay) avec les mêmes accès.
 *   - NOUVEAU (contextualisation de la référence) : pilule dorée
 *     « Démarrer » → /signup, visible uniquement sur très grand écran.
 *
 * Hauteur conservée à h-14 : le header est partagé par toutes les pages
 * publiques (modules, tarification, contact, legal, signup…) — tout
 * changement de hauteur casserait leurs espacements.
 */

// --- Vérification si l'utilisateur vient de l'application ---
// On détecte le paramètre ?from_app=true dans l'URL (ajouté par le bouton
// "Visiter le site" dans l'app) et on le persiste en sessionStorage.
// On sauvegarde aussi l'URL d'origine de l'application pour pouvoir
// y retourner via le bouton "Retourner à l'application".
function useCameFromApp(): { cameFromApp: boolean; appReturnUrl: string } {
  const [cameFromApp, setCameFromApp] = useState(false);
  const [appReturnUrl, setAppReturnUrl] = useState('/app');
  useEffect(() => {
    try {
      // 1. Vérifier le paramètre URL ?from_app=true
      const params = new URLSearchParams(window.location.search);
      if (params.get('from_app') === 'true') {
        sessionStorage.setItem('academia_from_app', 'true');
        // Sauvegarder l'URL de retour si fournie
        const returnUrl = params.get('return_url');
        if (returnUrl) {
          sessionStorage.setItem('academia_app_return_url', returnUrl);
          setAppReturnUrl(returnUrl);
        } else {
          // Construire l'URL de retour à partir du referer ou du sous-domaine actuel
          const savedUrl = sessionStorage.getItem('academia_app_return_url') || '/app';
          setAppReturnUrl(savedUrl);
        }
        // Nettoyer l'URL sans recharger la page
        params.delete('from_app');
        params.delete('return_url');
        const cleanUrl = params.toString()
          ? `${window.location.pathname}?${params.toString()}`
          : window.location.pathname;
        window.history.replaceState({}, '', cleanUrl);
      }
      // 2. Vérifier le flag en sessionStorage
      const isFromApp = sessionStorage.getItem('academia_from_app') === 'true';
      setCameFromApp(isFromApp);
      if (isFromApp) {
        const savedUrl = sessionStorage.getItem('academia_app_return_url') || '/app';
        setAppReturnUrl(savedUrl);
      }
    } catch {
      // sessionStorage indisponible (SSR, etc.)
    }
  }, []);
  return { cameFromApp, appReturnUrl };
}

// --- Items de navigation avec libellés texte ---
const navItems = [
  { label: 'Accueil', href: '/', isInstitutional: false },
  { label: 'Modules', href: '/modules', isInstitutional: false },
  { label: 'Tarification', href: '/tarification', isInstitutional: false },
  { label: 'Recrutement', href: '/jobs', isInstitutional: false },
  { label: 'Academia Federis', href: 'https://academiafederis.academiahelm.com', isInstitutional: true, external: true },
  // ⭐ Academia Community — l'espace clients/prospects DANS le produit (funnel marketing)
  { label: 'Communauté', href: '/community', isInstitutional: false },
  { label: 'Contact', href: '/contact', isInstitutional: false },
];

// --- Navigation desktop : liens texte + soulignement doré animé ---
function UnderlineNav({ items }: { items: typeof navItems }) {
  const [activeIndex, setActiveIndex] = useState(0);

  useEffect(() => {
    const path = window.location.pathname;
    const idx = items.findIndex((item) => {
      if (item.href.includes('#')) return false;
      if (item.href === '/') return path === '/';
      return path.startsWith(item.href);
    });
    if (idx >= 0) setActiveIndex(idx);
  }, [items]);

  return (
    <nav className="flex items-center h-14">
      {items.map((item, index) => (
        <Link
          key={item.label}
          href={item.href}
          prefetch={true}
          onClick={() => setActiveIndex(index)}
          className={cn(
            'flex h-full items-center px-2.5 xl:px-3 text-[13px] font-medium transition-colors duration-200 whitespace-nowrap',
            item.isInstitutional
              ? // Lien institutionnel Academia Federis : chip discrète dorée conservée
                'mx-1 rounded-md border border-[#f5b335]/35 text-[#f5b335] font-semibold hover:border-[#f5b335]/70 hover:bg-[#f5b335]/10'
              : cn(
                  'lp-nav-link',
                  activeIndex === index
                    ? 'text-white'
                    : 'text-[#a9bcdf] hover:text-white',
                ),
          )}
          {...(item.external ? { target: '_blank', rel: 'noopener noreferrer' } : {})}
        >
          {item.label}
        </Link>
      ))}
    </nav>
  );
}

export function Header({
  /**
   * ⭐ T33 — Forcer le branding ACADEMIA HELM (logo + wordmark « Academia Helm »)
   * même si la page est ouverte sur un sous-domaine tenant (ex : lien public de
   * consultation des résultats partagé depuis le sous-domaine d’un patronat).
   * false (défaut) : comportement inchangé — sur un sous-domaine tenant, la
   * navbar affiche le logo et le nom de l’école du tenant.
   */
  forceAcademiaBrand = false,
}: {
  forceAcademiaBrand?: boolean;
} = {}) {
  const [open, setOpen] = useState(false);
  const scrolled = useScroll(10);
  const { cameFromApp, appReturnUrl } = useCameFromApp();
  const [tenantLogo, setTenantLogo] = useState<string | null>(null);
  const [tenantName, setTenantName] = useState<string | null>(null);
  const headerRef = useRef<HTMLElement | null>(null);

  // ⭐ Détecter si on est sur un sous-domaine tenant (ex: cspeb-eveildafriqueeducation.academiahelm.com)
  // Si oui, fetcher le logo et le nom de l'école pour les afficher dans la navbar.
  // ⭐ T33 — forceAcademiaBrand court-circuite la détection : la page publique
  // de consultation des résultats porte TOUJOURS le header de la plateforme
  // Academia Helm, quel que soit le sous-domaine d’ouverture du lien.
  useEffect(() => {
    if (typeof window === 'undefined' || forceAcademiaBrand) return;
    const hostname = window.location.hostname;
    // Le sous-domaine est la partie avant .academiahelm.com (ou .localhost)
    const baseDomain = 'academiahelm.com';
    const isTenantSubdomain =
      hostname.endsWith('.' + baseDomain) &&
      hostname !== 'www.' + baseDomain &&
      hostname !== baseDomain &&
      !hostname.startsWith('api.');

    if (!isTenantSubdomain) return;

    const subdomain = hostname.replace('.' + baseDomain, '');
    // Fetch le branding du tenant
    fetch(`/api/public/schools/by-subdomain/${subdomain}`)
      .then((res) => (res.ok ? res.json() : null))
      .then((data) => {
        if (data?.logoUrl) setTenantLogo(data.logoUrl);
        if (data?.schoolName) setTenantName(data.schoolName);
      })
      .catch(() => {});
  }, [forceAcademiaBrand]);

  // Bloquer le scroll quand le menu mobile est ouvert
  useEffect(() => {
    if (open) {
      document.body.style.overflow = 'hidden';
    } else {
      document.body.style.overflow = '';
    }
    return () => {
      document.body.style.overflow = '';
    };
  }, [open]);

  return (
    <header
      ref={headerRef}
      className={cn(
        'fixed top-0 left-0 right-0 z-50 w-full transition-all duration-300',
        // ⭐ Refonte 2026-12 : navy profond plein écran + fine bordure,
        // backdrop-blur au scroll (design minimal de la référence).
        'bg-[#0a1d3f] supports-[backdrop-filter]:bg-[#0a1d3f]/92 backdrop-blur-md',
        scrolled ? 'border-b border-white/12 shadow-[0_10px_30px_-18px_rgba(0,0,0,0.6)]' : 'border-b border-white/8',
      )}
    >
      <nav className="mx-auto flex h-14 w-full max-w-[78rem] items-center justify-between px-4 sm:px-8 lg:px-10">
        {/* Logo + Wordmark */}
        <Link
          href="/"
          prefetch={true}
          className="flex items-center space-x-2.5 group transition-transform duration-200 hover:scale-[1.03] flex-shrink-0"
        >
          <LogoCircle size={34} animated={false} logoUrl={tenantLogo || undefined} />
          <span className="lp-display font-bold text-[15px] sm:text-lg text-white whitespace-nowrap tracking-tight">
            {tenantName || (<>Academia<span className="text-[#f5b335] ml-1">Helm</span></>)}
          </span>
        </Link>

        {/* Desktop Navigation — liens texte + CTA (boutons d'origine conservés) */}
        <div className="hidden lg:flex items-center gap-3">
          <UnderlineNav items={navItems} />

          {/* Icône portail / Retour app — conservée à l'identique */}
          <div className="ml-1 pl-3 border-l border-white/15 flex-shrink-0 flex items-center gap-2.5">
            {cameFromApp ? (
              <Link
                href={appReturnUrl}
                prefetch={true}
                aria-label="Retourner à l'application"
                className={cn(
                  'bg-[#f5b335] text-[#0b2f73] p-2.5 rounded-md min-h-[40px] min-w-[40px]',
                  'hover:bg-[#f7c359] transition-all duration-200',
                  'shadow-sm hover:shadow-md transform hover:-translate-y-0.5',
                  'inline-flex items-center justify-center',
                )}
              >
                <ArrowRight className="w-5 h-5" />
              </Link>
            ) : (
              <Link
                href="/portal"
                prefetch={true}
                aria-label="Accéder au portail"
                className={cn(
                  'text-[#f5b335] hover:text-[#f7c359]',
                  'transition-all duration-200',
                  'hover:scale-110',
                  'inline-flex items-center justify-center',
                  'rounded-full p-2',
                )}
                style={{ animation: 'portalPulse 2s ease-in-out infinite' }}
              >
                <DoorOpen className="w-6 h-6" style={{ animation: 'portalIconGlow 2s ease-in-out infinite' }} />
              </Link>
            )}

            {/* ⭐ NOUVEAU (refonte 2026-12) : CTA pilule dorée « Démarrer »
                — contextualisation du bouton principal de la référence.
                Visible sur très grand écran uniquement (la nav est dense). */}
            <Link
              href="/signup"
              prefetch={true}
              className="hidden xl:inline-flex items-center gap-2 rounded-full bg-[#f5b335] text-[#0b2f73] px-5 py-2 text-[13px] font-bold hover:bg-[#f7c359] transition-all duration-200 shadow-[0_8px_20px_-8px_rgba(245,179,53,0.6)] hover:-translate-y-0.5 whitespace-nowrap"
            >
              Démarrer
              <ArrowRight className="w-3.5 h-3.5" />
            </Link>
          </div>
        </div>

        {/* Mobile Menu Button */}
        <button
          onClick={() => setOpen(!open)}
          className={cn(
            'p-2.5 rounded-lg min-h-[44px] min-w-[44px] flex items-center justify-center',
            'text-white',
            'hover:bg-white/10 transition-colors duration-200',
            'focus:outline-none focus:ring-2 focus:ring-[#f5b335] focus:ring-offset-2 focus:ring-offset-[#0a1d3f]',
            'lg:hidden',
          )}
          aria-expanded={open}
          aria-controls="mobile-menu"
          aria-label="Toggle menu"
        >
          <MenuToggleIcon open={open} className="size-5" duration={300} />
        </button>
      </nav>

      {/* Mobile Menu — Portal (tous les accès d'origine conservés) */}
      <MobileMenu open={open}>
        <div className="flex h-full flex-col">
          <div className="grid gap-y-1 flex-1">
            {navItems.map((item) => (
              <Link
                key={item.label}
                href={item.href}
                onClick={() => setOpen(false)}
                {...(item.external ? { target: '_blank', rel: 'noopener noreferrer' } : {})}
                className={cn(
                  'px-4 py-3 rounded-lg text-[15px] font-medium transition-all duration-200',
                  item.isInstitutional
                    ? 'text-[#f5b335] font-semibold border border-[#f5b335]/35 bg-[#f5b335]/8 hover:bg-[#f5b335]/15'
                    : 'text-[#dce6f8] hover:text-white hover:bg-white/10',
                )}
              >
                {item.label}
              </Link>
            ))}
          </div>

          {/* CTA mobile + bouton portail / retour app — mêmes destinations */}
          <div className="pt-4 mt-2 border-t border-white/12 space-y-3">
            <Link
              href="/signup"
              onClick={() => setOpen(false)}
              className="w-full inline-flex items-center justify-center gap-2 rounded-full bg-[#f5b335] text-[#0b2f73] px-5 py-3.5 text-sm font-bold min-h-[48px] hover:bg-[#f7c359] transition-colors"
            >
              Démarrer maintenant
              <ArrowRight className="w-4 h-4" />
            </Link>
            <div className="flex items-center justify-center">
              {cameFromApp ? (
                <Link
                  href={appReturnUrl}
                  onClick={() => setOpen(false)}
                  aria-label="Retourner à l'application"
                  className={cn(
                    'bg-[#f5b335] text-[#0b2f73] p-2.5 rounded-md min-h-[44px] min-w-[44px]',
                    'hover:bg-[#f7c359] transition-all duration-200',
                    'inline-flex items-center justify-center',
                  )}
                >
                  <ArrowRight className="w-6 h-6" />
                </Link>
              ) : (
                <Link
                  href="/portal"
                  onClick={() => setOpen(false)}
                  aria-label="Accéder au portail"
                  className={cn(
                    'text-[#f5b335] hover:text-[#f7c359]',
                    'transition-all duration-200',
                    'hover:scale-110',
                    'inline-flex items-center justify-center',
                    'rounded-full p-2.5',
                  )}
                  style={{ animation: 'portalPulse 2s ease-in-out infinite' }}
                >
                  <DoorOpen className="w-7 h-7" style={{ animation: 'portalIconGlow 2s ease-in-out infinite' }} />
                </Link>
              )}
            </div>
          </div>
        </div>
      </MobileMenu>
    </header>
  );
}

// --- Mobile Menu Portal ---
type MobileMenuProps = React.ComponentProps<'div'> & {
  open: boolean;
};

function MobileMenu({ open, children, className, ...props }: MobileMenuProps) {
  if (!open || typeof window === 'undefined') return null;

  return createPortal(
    <div
      id="mobile-menu"
      className={cn(
        'bg-[#0a1d3f]/97 supports-[backdrop-filter]:bg-[#0a1d3f]/90 backdrop-blur-lg',
        'fixed top-14 right-0 bottom-0 left-0 z-40 flex flex-col overflow-hidden border-y lg:hidden',
      )}
    >
      <div
        data-slot={open ? 'open' : 'closed'}
        className={cn(
          'data-[slot=open]:animate-in data-[slot=open]:zoom-in-97 ease-out',
          'size-full p-4',
          className,
        )}
        {...props}
      >
        {children}
      </div>
    </div>,
    document.body,
  );
}
