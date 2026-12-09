/**
 * ============================================================================
 * PORTAIL CENSEUR — MODULE PARAMÈTRES (/app/censeur/settings)
 * ============================================================================
 * ⭐ 2026-12-08 — « Ma signature » de censeur : enregistrée UNE FOIS ici,
 * appliquée automatiquement sur les documents officiels de la surveillance
 * pédagogique (conseils de classe, visites de classes…).
 * ============================================================================
 */

import StaffPortalSignaturePage from '@/components/settings/StaffPortalSignaturePage';

export default function CenseurSettingsPage() {
  return (
    <StaffPortalSignaturePage
      roleLabel="de censeur"
      applicationHint="sur les documents officiels de la surveillance pédagogique"
    />
  );
}
