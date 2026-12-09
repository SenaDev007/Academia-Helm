/**
 * ============================================================================
 * PORTAIL SECRÉTAIRE — MODULE PARAMÈTRES (/app/secretaire/settings)
 * ============================================================================
 * ⭐ 2026-12-08 — « Ma signature » de secrétaire : enregistrée UNE FOIS ici,
 * appliquée automatiquement sur les documents officiels du secrétariat.
 * ============================================================================
 */

import StaffPortalSignaturePage from '@/components/settings/StaffPortalSignaturePage';

export default function SecretaireSettingsPage() {
  return (
    <StaffPortalSignaturePage
      roleLabel="de secrétaire"
      applicationHint="sur les documents administratifs du secrétariat"
    />
  );
}
