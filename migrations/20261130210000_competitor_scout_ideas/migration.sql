-- Ricerca candidati: idee di articoli da altre fonti (30/11).
--
-- La pagina «Venditori candidati» guadagna quattro tab che cercano articoli
-- nuovi fuori dal giro eBay:
--   * NOVELTY  inserzioni pubblicate da poco dalle print farm in anagrafica;
--   * VARIANT  varianti di un articolo che vende, per altri modelli e marche;
--   * ETSY     inserzioni Etsy trovate cercando la stampa 3D;
--   * MODEL    modelli in tendenza su Printables e MakerWorld.
-- I modelli passano da un filtro (colonna `screen`): restano fuori gli oggetti
-- per chi ha una stampante, i marchi di terzi e i gadget a pochi euro.
-- CompetitorScoutIdea tiene l'idea e il suo confronto con eBay Italia e
-- Amazon Italia. È separata da CompetitorScoutSeed: non entra nel giro
-- notturno e non cambia la coda dei venditori.
--
-- Solo schema `product`, solo oggetti nuovi. Idempotente e additiva.

DO $$
BEGIN
  CREATE TYPE "product"."CompetitorScoutIdeaSource" AS ENUM ('NOVELTY', 'VARIANT', 'ETSY', 'MODEL');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

CREATE TABLE IF NOT EXISTS "product"."CompetitorScoutIdea" (
  "id" TEXT NOT NULL,
  "source" "product"."CompetitorScoutIdeaSource" NOT NULL,
  "key" TEXT NOT NULL,
  "title" TEXT NOT NULL,
  "sourceTitle" TEXT,
  "imageUrl" TEXT,
  "url" TEXT,
  "site" TEXT,
  "sourceName" TEXT,
  "price" DECIMAL(12,2),
  "currency" TEXT,
  "signal" DOUBLE PRECISION,
  "stats" JSONB,
  "license" TEXT,
  "commercialUse" BOOLEAN,
  "screen" TEXT,
  "screenNote" TEXT,
  "weOwn" BOOLEAN NOT NULL DEFAULT false,
  "parentKey" TEXT,
  "parentTitle" TEXT,
  "variantLabel" TEXT,
  "ebayQuery" TEXT,
  "ebayResultCount" INTEGER,
  "ebayRelevantCount" INTEGER,
  "ebaySellerCount" INTEGER,
  "ebayMinPrice" DECIMAL(12,2),
  "ebayMedianPrice" DECIMAL(12,2),
  "ebayNewListingCount" INTEGER,
  "weSellOnEbay" BOOLEAN,
  "ebayCheckedAt" TIMESTAMPTZ(6),
  "amazonCount" INTEGER,
  "amazonCheckedAt" TIMESTAMPTZ(6),
  "dismissedAt" TIMESTAMPTZ(6),
  "firstSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "lastSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(6) NOT NULL,

  CONSTRAINT "CompetitorScoutIdea_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX IF NOT EXISTS "CompetitorScoutIdea_source_key_key"
  ON "product"."CompetitorScoutIdea"("source", "key");

CREATE INDEX IF NOT EXISTS "CompetitorScoutIdea_source_dismissedAt_idx"
  ON "product"."CompetitorScoutIdea"("source", "dismissedAt");

CREATE INDEX IF NOT EXISTS "CompetitorScoutIdea_parentKey_idx"
  ON "product"."CompetitorScoutIdea"("parentKey");
