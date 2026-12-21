'use client';

/**
 * ============================================================================
 * PAGE — Boîte de réception WhatsApp (réponses des parents)
 * ============================================================================
 *
 * ⭐ 2026-12-21 — Wrapper mince : toute l'UI vit désormais dans
 *    `@/components/communication/WhatsAppInboxPanel` afin d'être rendue
 *    AUSSI dans le panneau principal du module Helm Connect (rail
 *    « Réponses WhatsApp » de WhatsAppChat.tsx — demande du promoteur :
 *    l'entrée doit être visible DANS Helm Connect, pas seulement ici).
 * ============================================================================
 */

import React from 'react';
import { ModuleContentArea } from '@/components/modules/blueprint';
import WhatsAppInboxPanel from '@/components/communication/WhatsAppInboxPanel';

export default function WhatsAppInboxPage() {
  return (
    <ModuleContentArea>
      <WhatsAppInboxPanel />
    </ModuleContentArea>
  );
}
