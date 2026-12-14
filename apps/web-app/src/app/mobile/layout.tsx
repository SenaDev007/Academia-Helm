/**
 * Mobile Layout
 *
 * Layout serveur pour /mobile/* (portails mobiles élève / parent).
 *
 * ⭐ PWA — ces portails sont pensés pour une utilisation mobile :
 * liaison au manifest de l'application (/manifest-app.webmanifest)
 * pour l'installation sur écran d'accueil.
 */

import type { Metadata } from 'next';

export const metadata: Metadata = {
  // ⛔ PWA DÉSACTIVÉE (2026-12-14, demande promoteur — voir
  //    src/lib/pwa/pwa-config.ts). Réactiver pour rouvrir l'installation :
  // manifest: '/manifest-app.webmanifest',
  // appleWebApp: {
  //   capable: true,
  //   statusBarStyle: 'default',
  //   title: 'Academia Helm',
  // },
};

export default function MobileLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return <>{children}</>;
}
