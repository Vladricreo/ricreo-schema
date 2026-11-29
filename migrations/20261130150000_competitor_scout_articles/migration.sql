-- Venditori candidati: articoli, scheda di mercato e coda per venduto (30/11).
--
-- La ricerca candidati diventa anche una ricerca di articoli:
--   * CompetitorScoutSeed tiene per ogni articolo cercato la scheda di mercato
--     dell'ultima ricerca eBay (venditori, prezzo minimo e mediano, inserzioni
--     nuove degli ultimi 60 giorni, se lo vendiamo già), la domanda stimata al
--     mese e un punteggio di opportunità. Ospita anche gli articoli sconosciuti
--     scoperti nei negozi dei candidati (kind DISCOVERED, mai cercati:
--     lastScoutedAt diventa facoltativo) e lo scarto dalla vista «Articoli».
--   * CompetitorSellerCandidate.rankScore ordina la coda per articoli in
--     comune, domanda degli articoli, venduto e quota di stampa 3D;
--     autoDismissReason segna i generalisti scartati dal sistema.
--
-- Solo schema `product`: un enum nuovo, colonne nuove facoltative o con
-- default, un NOT NULL tolto, due indici. Idempotente e additiva.

DO $$
BEGIN
  CREATE TYPE "product"."CompetitorScoutSeedKind" AS ENUM ('COMPETITOR', 'OURS', 'QUERY', 'DISCOVERED');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

ALTER TABLE "product"."CompetitorScoutSeed"
  ADD COLUMN IF NOT EXISTS "kind" "product"."CompetitorScoutSeedKind",
  ADD COLUMN IF NOT EXISTS "title" TEXT,
  ADD COLUMN IF NOT EXISTS "imageUrl" TEXT,
  ADD COLUMN IF NOT EXISTS "listingUrl" TEXT,
  ADD COLUMN IF NOT EXISTS "sourceName" TEXT,
  ADD COLUMN IF NOT EXISTS "weOwn" BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS "lifetimeUnits" INTEGER,
  ADD COLUMN IF NOT EXISTS "monthlyUnits" DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS "sellerCount" INTEGER,
  ADD COLUMN IF NOT EXISTS "minPrice" DECIMAL(12,2),
  ADD COLUMN IF NOT EXISTS "medianPrice" DECIMAL(12,2),
  ADD COLUMN IF NOT EXISTS "currency" TEXT,
  ADD COLUMN IF NOT EXISTS "newListingCount" INTEGER,
  ADD COLUMN IF NOT EXISTS "weSellOnEbay" BOOLEAN,
  ADD COLUMN IF NOT EXISTS "opportunityScore" DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS "shopIds" TEXT[] DEFAULT ARRAY[]::TEXT[],
  ADD COLUMN IF NOT EXISTS "discoveredAt" TIMESTAMPTZ(6),
  ADD COLUMN IF NOT EXISTS "dismissedAt" TIMESTAMPTZ(6);

ALTER TABLE "product"."CompetitorScoutSeed" ALTER COLUMN "lastScoutedAt" DROP NOT NULL;

CREATE INDEX IF NOT EXISTS "CompetitorScoutSeed_marketplaceKey_opportunityScore_idx"
  ON "product"."CompetitorScoutSeed"("marketplaceKey", "opportunityScore" DESC);

ALTER TABLE "product"."CompetitorSellerCandidate"
  ADD COLUMN IF NOT EXISTS "articleDemand" DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS "rankScore" DOUBLE PRECISION NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS "autoDismissReason" TEXT;

CREATE INDEX IF NOT EXISTS "CompetitorSellerCandidate_status_rankScore_idx"
  ON "product"."CompetitorSellerCandidate"("status", "rankScore" DESC);
