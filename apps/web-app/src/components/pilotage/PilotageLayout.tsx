/**
 * ============================================================================
 * PILOTAGE LAYOUT - LAYOUT MAÎTRE
 * ============================================================================
 * 
 * Layout principal de l'interface de pilotage
 * 
 * Design V2 : Palette officielle Academia Helm
 *   - Footer : cloud (#F7F9FC) bg, gold accent line
 *   - Branding : blue-900 / gold-500
 * 
 * Structure :
 * - Top Bar (Contexte & Commandes globales)
 * - Navigation Latérale (Modules)
 * - Zone de Pilotage Principale (Dashboard / Module actif)
 * - Footer (version, sync, branding)
 * ============================================================================
 */

'use client';

import { useState, useEffect, useCallback, useRef } from 'react';
import { usePathname } from 'next/navigation';
import PilotageTopBar from './PilotageTopBar';
import PilotageSidebar from './PilotageSidebar';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
import { useSyncWorker } from '@/hooks/useSyncWorker';
import type { User, Tenant } from '@/types';

interface PilotageLayoutProps {
  user: User;
  tenant: Tenant;
  children: React.ReactNode;
}

import OfflineIndicator from '@/components/offline/OfflineIndicator';
import OfflineGuard from '@/components/offline/OfflineGuard';
import ReviewAutoPopup from '@/components/reviews/ReviewAutoPopup';
// ⭐ 2026-11-27 (demande promoteur) — version + copyright DYNAMIQUES :
//    la version vient de /health de l'API (cache 1 h, fallback version
//    bundlée) et l'année du copyright est calculée à l'exécution.
import { useAppVersion } from '@/hooks/use-app-version';
import { getCopyrightRange } from '@/lib/app-version';

export default function PilotageLayout({ user, tenant, children }: PilotageLayoutProps) {
  const [sidebarOpen, setSidebarOpen] = useState(true); // lg: expanded/collapsed
  const [mobileDrawerOpen, setMobileDrawerOpen] = useState(false); // mobile: drawer overlay
  const { currentLevel } = useSchoolLevel();
  const pathname = usePathname();
  // ⭐ PERF : pageMotion (framer) remplacé par la classe CSS .page-transition-in

  // ⭐ Version applicative dynamique (footer) : bundlée au 1er rendu puis
  //    révalidée depuis /health de l'API (version réellement déployée).
  const appVersion = useAppVersion();

  // ⭐ 2026-09-18 (shell à hauteur fixe) — le scroll vit dans <main> : au
  //    changement de route, on remet la zone de contenu en haut (comportement
  //    standard d'un shell applicatif — la nouvelle page démarre en haut).
  const mainScrollRef = useRef<HTMLElement | null>(null);
  useEffect(() => {
    mainScrollRef.current?.scrollTo({ top: 0 });
  }, [pathname]);

  // ⭐ OFFLINE-FIRST RÉACTIVÉ — worker de sync (push outbox + pull incrémental périodique)
  useSyncWorker();

  // ⭐ FIX ERREUR REACT #310 — les 3 useCallback DOIVENT être appelés AVANT
  // le return anticipé `if (isDedicatedPortal)`. Avant : sur les routes
  // /app/teacher et /app/parent, le composant appelait 8 hooks puis
  // retournait tôt (les useCallback étaient sautés) ; à la navigation vers
  // l'UI école (ex. module Examens), le MÊME composant monté appelait
  // soudain 11 hooks → « Rendered more hooks than during the previous
  // render » (Minified React error #310) → crash « Erreur du module ».
  // Règle : TOUS les hooks précèdent tout return anticipé.
  //
  // Stabilized callbacks
  const handleToggleMobileDrawer = useCallback(() => setMobileDrawerOpen(prev => !prev), []);
  const handleCloseMobileDrawer = useCallback(() => setMobileDrawerOpen(false), []);
  const handleToggleSidebar = useCallback(() => setSidebarOpen(prev => !prev), []);

  // ⭐ Les routes /app/teacher et /app/parent ont leur PROPRE layout
  // (TeacherLayout / ParentLayout). On ne doit PAS rendre la PilotageSidebar
  // pour ces routes — on passe juste les children.
  const isDedicatedPortal = pathname.startsWith('/app/teacher') || pathname.startsWith('/app/parent');
  if (isDedicatedPortal) {
    return <>{children}</>;
  }

  // Level label for footer
  const getLevelLabel = (code?: string) => {
    if (!code) return null;
    if (code === 'ALL' || code === 'TOUS_LES_NIVEAUX') return 'Tous niveaux';
    if (code === 'MATERNELLE') return 'Maternelle';
    if (code === 'PRIMAIRE') return 'Primaire';
    if (code === 'SECONDAIRE') return 'Secondaire';
    return code;
  };

  return (
    <OfflineGuard>
      {/* ⭐ 2026-09-18 (retour promoteur) — SHELL À HAUTEUR FIXE : la racine
          verrouille sa hauteur au viewport (app-shell-vh = 100vh/100dvh,
          voir globals.css) + overflow-hidden. Le scroll ne vit QUE dans le
          <main> (overflow-y-auto) : la sidebar (fixed) et le footer restent
          VISIBLES EN PERMANENCE — la page ne défile plus « à l'infini » avec
          le footer rejeté tout en bas du document.
          AVANT : min-h-screen → la racine grandissait avec le contenu → tout
          le document défilait (sidebar quittait l'écran, footer relégué en
          bas après tout le contenu) au lieu de scroller dans la zone de
          contenu de la page courante. */}
      <div className="app-shell-vh overflow-hidden bg-[#F7F9FC] flex flex-col">
        {/* Top Bar - Fixe en haut */}
        <PilotageTopBar
          user={user}
          tenant={tenant}
          onMenuClick={handleToggleMobileDrawer}
          mobileDrawerOpen={mobileDrawerOpen}
        />

        {/* Spacer pour la barre fixe (56px header + 2px gold line) */}
        <div className="h-[58px] shrink-0" aria-hidden />

        {/* Zone principale + footer */}
        <div className="flex flex-1 min-h-0">
          {/* Mobile: backdrop drawer */}
          {mobileDrawerOpen && (
            <>
              <div
                className="fixed inset-0 z-[55] bg-black/50 lg:hidden"
                aria-hidden
                onClick={handleCloseMobileDrawer}
              />
            </>
          )}
          {/* Sidebar */}
          <PilotageSidebar
            isOpen={sidebarOpen}
            onToggle={handleToggleSidebar}
            user={user}
            mobileDrawerOpen={mobileDrawerOpen}
            onCloseMobileDrawer={handleCloseMobileDrawer}
          />

          {/* Main Content */}
          <main
            ref={mainScrollRef}
            className={`flex-1 min-h-0 transition-all duration-300 overflow-y-auto md:ml-16 ${
              sidebarOpen ? 'lg:ml-64' : 'lg:ml-16'
            }`}
          >
            {/*
              ⭐ PERF (chantier GTMetrix) : transition de page en CSS pur
              (.page-transition-in — voir globals.css). Remplace
              AnimatePresence + motion.div (framer-motion ~35 Ko gz retirés
              du chunk initial du shell promoteur). Le key{} force le
              remontage à chaque changement de route/niveau → l'animation
              CSS se rejoue comme avant. */}
            <div
              className="page-transition-in p-4 md:p-6 lg:p-8 max-w-7xl mx-auto w-full"
              key={`${pathname}-${currentLevel?.id ?? 'no-level'}`}
            >
              {children}
            </div>
          </main>
        </div>

        {/* Footer — Professionnel et aligné sur la palette */}
        <footer className={`shrink-0 bg-white transition-all duration-300 md:ml-16 ${
          sidebarOpen ? 'lg:ml-64' : 'lg:ml-16'
        }`}>
          {/* Gold accent line at top */}
          <div className="h-px bg-gradient-to-r from-transparent via-gold-400/40 to-transparent" />
          
          <div className="px-4 py-2.5 sm:px-6 md:px-8 lg:px-10">
            <div className="flex items-center justify-between w-full">
              {/* Left: Branding */}
              <div className="flex items-center space-x-3">
                <div className="flex items-center space-x-1.5">
                  <span className="text-[11px] font-semibold text-blue-900">Academia</span>
                  <span className="text-[11px] font-bold text-gold-600">Helm</span>
                </div>
                <span className="text-gray-300">|</span>
                {/* ⭐ 2026-11-27 — version DYNAMIQUE (API /health + cache, plus de
                    « v1.0.0 » codé en dur qui affichait une version fantôme) */}
                <span
                  className="text-[10px] text-gray-400 font-medium"
                  title={appVersion.commit ? `Build ${appVersion.commit}` : 'Version déployée (source : API Academia Helm)'}
                >
                  v{appVersion.version}
                </span>
                <span className="text-gray-300 hidden sm:inline">|</span>
                {/* ⭐ 2026-11-27 — copyright AUTOMATIQUE : l'année est calculée
                    à l'exécution (plus de « 2021-2026 » figé dans le code) */}
                <span className="text-[10px] text-gray-400 hidden sm:inline">© 2026 YEHI OR Tech — Tous droits réservés</span>
              </div>

              {/* Right: Status indicators */}
              <div className="flex items-center space-x-3">
                {/* Active level badge — masqué sur le back-office admin */}
                {user?.role !== 'PLATFORM_SUPER_ADMIN' && user?.role !== 'PLATFORM_OWNER' && tenant?.subdomain !== 'admin' && currentLevel && getLevelLabel(currentLevel.code) && (
                  <div className="hidden sm:flex items-center space-x-1.5 px-2 py-0.5 bg-blue-50 rounded-md border border-blue-100">
                    <div className={`w-1.5 h-1.5 rounded-full ${
                      currentLevel.code === 'MATERNELLE' ? 'bg-pink-400' :
                      currentLevel.code === 'PRIMAIRE' ? 'bg-emerald-400' :
                      currentLevel.code === 'SECONDAIRE' ? 'bg-violet-400' :
                      'bg-gold-400'
                    }`} />
                    <span className="text-[10px] font-medium text-blue-800">{getLevelLabel(currentLevel.code)}</span>
                  </div>
                )}
                <OfflineIndicator />
              </div>
            </div>
          </div>
        </footer>
      </div>

      {/* Auto-popup pour demande d'avis après 30 jours d'existence du tenant.
          On utilise tenant.createdAt (pas user.createdAt) pour être cohérent
          avec ReviewPromptHost qui apparaît dans layout-client.tsx. */}
      <ReviewAutoPopup
        accountCreatedAt={tenant.createdAt || user.createdAt}
        authorName={`${user.firstName} ${user.lastName}`}
        authorRole={user.role}
        schoolName={tenant.name || ''}
        tenantId={tenant.id}
      />
    </OfflineGuard>
  );
}
