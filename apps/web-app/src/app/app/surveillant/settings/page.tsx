/**
 * ============================================================================
 * PORTAIL SURVEILLANT — MODULE PARAMÈTRES (/app/surveillant/settings)
 * ============================================================================
 * ⭐ 2026-12-08 — « Ma signature » de surveillant : enregistrée UNE FOIS ici,
 * appliquée automatiquement sur les documents officiels de la vie scolaire.
 * ============================================================================
 */

import StaffPortalSignaturePage from '@/components/settings/StaffPortalSignaturePage';

export default function SurveillantSettingsPage() {
  return (
    <StaffPortalSignaturePage
      roleLabel="de surveillant"
      applicationHint="sur les documents officiels de la vie scolaire"
    />
  );
}
