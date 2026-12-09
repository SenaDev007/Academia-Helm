-- ⭐ 2026-12-08 — Signature self-service du staff (tous métiers)
-- Module Paramètres « Ma signature » : le secrétaire, le comptable, le
-- secrétaire-comptable, le censeur, le surveillant, l'économome, l'intendant,
-- l'enseignant, le directeur… dessine SA signature UNE FOIS dans SON module
-- Paramètres. Elle est injectée automatiquement :
--   - sur les reçus de paiement (Finance — ReceiptFinanceService via
--     DocumentSealsService.getAccountantSeals) ;
--   - sur les reçus d'achat (Academia Shop — ShopReceiptService).

ALTER TABLE "staff" ADD COLUMN IF NOT EXISTS "signatureDataUrl" TEXT;
