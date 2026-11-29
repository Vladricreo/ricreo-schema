-- Venditori candidati: venduto delle inserzioni trovate (30/11).
--
-- L'analisi del negozio legge da eBay (Trading GetItem) i pezzi venduti delle
-- inserzioni trovate dalle ricerche. Finora il dato si vedeva solo subito dopo
-- l'analisi. Qui si salva, così la coda si può ordinare per chi vende di più:
--   * CompetitorSellerCandidateHit.quantitySold / soldCheckedAt: totale vita
--     della singola inserzione e quando è stato letto;
--   * CompetitorSellerCandidate.soldUnits / soldRevenue / soldListings /
--     soldCheckedAt: somma sulle inserzioni lette, incasso stimato al prezzo
--     attuale, quante inserzioni hanno dato il dato.
--
-- Solo schema `product`, solo colonne nuove e facoltative. Idempotente e additiva.

ALTER TABLE "product"."CompetitorSellerCandidateHit"
  ADD COLUMN IF NOT EXISTS "quantitySold" INTEGER,
  ADD COLUMN IF NOT EXISTS "soldCheckedAt" TIMESTAMPTZ(6);

ALTER TABLE "product"."CompetitorSellerCandidate"
  ADD COLUMN IF NOT EXISTS "soldUnits" INTEGER,
  ADD COLUMN IF NOT EXISTS "soldRevenue" DECIMAL(12,2),
  ADD COLUMN IF NOT EXISTS "soldListings" INTEGER,
  ADD COLUMN IF NOT EXISTS "soldCheckedAt" TIMESTAMPTZ(6);
