/**
 * Tenant Switch Service
 * 
 * Service pour gérer le changement de tenant actif
 * pour les utilisateurs SUPER_DIRECTOR (promoteurs)
 */

import { offlineFetch } from '@/lib/offline/offline-fetch';
import { pushOutbox } from '@/lib/offline/sync-engine.service';
import { networkDetectionService } from '@/lib/offline/network-detection.service';
import apiClient from '@/lib/api/client';
import type { Tenant } from '@/types';
import { redirectToTenant } from '@/lib/utils/tenant-redirect';

function getTenantId(): string {
  if (typeof document === 'undefined') return '';
  const match = document.cookie.match(/(?:(?:^|.*;\s*)x-tenant-id\s*\=\s*([^;]*).*$)|^.*$/);
  return match ? decodeURIComponent(match[1]) : '';
}

/**
 * Change le tenant actif pour l'utilisateur connecté
 * Redirige vers le sous-domaine du nouveau tenant avec logging
 * 
 * NOTE: This operation requires online — it involves a redirect and server-side session update.
 */
export async function switchTenant(tenantId: string, subdomain: string): Promise<void> {
  try {
    // ⭐ GARDE-FOU CHANGEMENT D'ÉCOLE + ANTI-PERTE (2026-12-13) : tant que la
    //    session appartient ENCORE à l'école courante, pousser les écritures
    //    PENDING de sa file outbox. Après le switch, le JWT portera la
    //    NOUVELLE école : rejouer ces événements alors les écrirait dans la
    //    mauvaise école (le serveur n'applique que le tenant du JWT) et les
    //    données locales de l'ancienne école seront purgées à l'arrivée sur
    //    le nouveau tenant (ensureTenantCacheCoherence). Best-effort : un
    //    échec réseau ne bloque JAMAIS le changement d'établissement.
    try {
      const currentTenantId = getTenantId();
      if (currentTenantId && networkDetectionService.isConnected()) {
        await pushOutbox(currentTenantId);
      }
    } catch (flushError) {
      console.warn('[TenantSwitch] Flush outbox pré-switch échoué (non bloquant):', flushError);
    }

    // Mettre à jour le tenant actif côté backend
    await apiClient.post('/auth/switch-tenant', { tenantId });
    
    // Rediriger vers le sous-domaine du nouveau tenant avec logging
    await redirectToTenant({
      tenantId,
      tenantSlug: subdomain,
      path: '/app',
    });
  } catch (error) {
    console.error('Error switching tenant:', error);
    throw new Error('Erreur lors du changement d\'établissement');
  }
}

/**
 * Récupère la liste des tenants accessibles pour l'utilisateur actuel
 */
export async function getAccessibleTenants(): Promise<Tenant[]> {
  try {
    return await offlineFetch<Tenant[]>('/auth/accessible-tenants', 'local_tenant_context', {
      tenantId: getTenantId(),
    });
  } catch (error) {
    console.error('Error fetching accessible tenants:', error);
    return [];
  }
}
