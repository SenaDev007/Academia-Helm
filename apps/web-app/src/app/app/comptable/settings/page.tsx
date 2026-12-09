/**
 * ============================================================================
 * PORTAIL COMPTABLE — MODULE PARAMÈTRES (/app/comptable/settings)
 * ============================================================================
 * ⭐ 2026-12-08 — « Ma signature » de comptable : enregistrée UNE FOIS ici,
 * appliquée automatiquement sur LES REÇUS DE PAIEMENT (module Finances —
 * Encaissements) ET SUR LES REÇUS D'ACHAT (module Academia Shop), ainsi que
 * sur les documents financiers officiels.
 * ============================================================================
 */

import StaffPortalSignaturePage from '@/components/settings/StaffPortalSignaturePage';

export default function ComptableSettingsPage() {
  return (
    <StaffPortalSignaturePage
      roleLabel="de comptable"
      applicationHint="sur les reçus de paiement, les reçus d'achat (Academia Shop) et les documents financiers"
    />
  );
}
