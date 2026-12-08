/**
 * ============================================================================
 * PORTAIL SECRÉTAIRE-COMPTABLE — MODULE PARAMÈTRES
 * (/app/secretaire-comptable/settings)
 * ============================================================================
 * ⭐ 2026-12-08 — « Ma signature » de secrétaire-comptable : enregistrée UNE
 * FOIS ici, appliquée automatiquement sur LES REÇUS DE PAIEMENT (module
 * Finances — Encaissements) ET SUR LES REÇUS D'ACHAT (module Academia Shop),
 * ainsi que sur les documents administratifs et financiers du secrétariat.
 * ============================================================================
 */

import StaffPortalSignaturePage from '@/components/settings/StaffPortalSignaturePage';

export default function SecretaireComptableSettingsPage() {
  return (
    <StaffPortalSignaturePage
      roleLabel="de secrétaire-comptable"
      applicationHint="sur les reçus de paiement, les reçus d'achat (Academia Shop) et les documents financiers"
    />
  );
}
