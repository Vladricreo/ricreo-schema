-- Venditori candidati: coda persistente della ricerca concorrenti (29/11).
--
-- La ricerca «Venditori candidati» cerca su eBay i nostri prodotti e conta su
-- quanti articoli diversi compare ogni venditore. Finora i risultati vivevano
-- solo nella pagina e gli scarti nel browser. Qui diventano dati:
--   * CompetitorSellerCandidate: un venditore trovato, con esito della revisione
--     (in coda, aggiunto in anagrafica, scartato) e ultima analisi del negozio;
--   * CompetitorSellerCandidateHit: le sue inserzioni che corrispondono a un
--     nostro prodotto;
--   * CompetitorScoutSeed: i nostri prodotti già cercati, per far ripartire il
--     giro notturno da quelli mai cercati o cercati da più tempo.
-- Il giro notturno usa CompetitorCronRun con il nuovo job SELLER_SCOUT.
--
-- Solo schema `product`, solo oggetti nuovi. Idempotente e additiva.

ALTER TYPE "product"."CompetitorCronJob" ADD VALUE IF NOT EXISTS 'SELLER_SCOUT';

DO $$
BEGIN
  CREATE TYPE "product"."CompetitorSellerCandidateStatus" AS ENUM ('PENDING', 'ACCEPTED', 'DISMISSED');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

CREATE TABLE IF NOT EXISTS "product"."CompetitorSellerCandidate" (
    "id" TEXT NOT NULL,
    "channel" "product"."StoreChannel" NOT NULL,
    "marketplaceKey" TEXT NOT NULL,
    "storeId" TEXT NOT NULL,
    "storeName" TEXT NOT NULL,
    "storeUrl" TEXT,
    "countryCode" TEXT,
    "city" TEXT,
    "feedbackScore" INTEGER,
    "feedbackPercentage" TEXT,
    "status" "product"."CompetitorSellerCandidateStatus" NOT NULL DEFAULT 'PENDING',
    "overlapCount" INTEGER NOT NULL DEFAULT 0,
    "copiedListingCount" INTEGER NOT NULL DEFAULT 0,
    "shopActiveListings" INTEGER,
    "shopSampled" INTEGER,
    "shopSimilarToOurs" INTEGER,
    "shopDeclared3d" INTEGER,
    "shopLikely3d" INTEGER,
    "shopAnalyzedAt" TIMESTAMPTZ(6),
    "competitorId" TEXT,
    "reviewedAt" TIMESTAMPTZ(6),
    "reviewedByUserId" INTEGER,
    "firstSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "lastSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "CompetitorSellerCandidate_pkey" PRIMARY KEY ("id")
);

CREATE TABLE IF NOT EXISTS "product"."CompetitorSellerCandidateHit" (
    "id" TEXT NOT NULL,
    "candidateId" TEXT NOT NULL,
    "marketplaceKey" TEXT NOT NULL,
    "externalItemId" TEXT NOT NULL,
    "restItemId" TEXT,
    "title" TEXT NOT NULL,
    "imageUrl" TEXT,
    "listingUrl" TEXT,
    "price" DECIMAL(12,2),
    "currency" TEXT NOT NULL DEFAULT 'EUR',
    "ourAsin" TEXT NOT NULL,
    "ourSku" TEXT,
    "ourTitle" TEXT NOT NULL,
    "score" DOUBLE PRECISION NOT NULL,
    "copiesOurBrand" BOOLEAN NOT NULL DEFAULT false,
    "firstSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "lastSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "CompetitorSellerCandidateHit_pkey" PRIMARY KEY ("id")
);

CREATE TABLE IF NOT EXISTS "product"."CompetitorScoutSeed" (
    "id" TEXT NOT NULL,
    "marketplaceKey" TEXT NOT NULL,
    "ourAsin" TEXT NOT NULL,
    "query" TEXT,
    "resultCount" INTEGER NOT NULL DEFAULT 0,
    "relevantCount" INTEGER NOT NULL DEFAULT 0,
    "lastScoutedAt" TIMESTAMPTZ(6) NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "CompetitorScoutSeed_pkey" PRIMARY KEY ("id")
);

CREATE INDEX IF NOT EXISTS "CompetitorSellerCandidate_status_overlapCount_idx"
  ON "product"."CompetitorSellerCandidate"("status", "overlapCount" DESC);

CREATE INDEX IF NOT EXISTS "CompetitorSellerCandidate_competitorId_idx"
  ON "product"."CompetitorSellerCandidate"("competitorId");

CREATE UNIQUE INDEX IF NOT EXISTS "CompetitorSellerCandidate_channel_storeId_key"
  ON "product"."CompetitorSellerCandidate"("channel", "storeId");

CREATE INDEX IF NOT EXISTS "CompetitorSellerCandidateHit_ourAsin_idx"
  ON "product"."CompetitorSellerCandidateHit"("ourAsin");

CREATE UNIQUE INDEX IF NOT EXISTS "CompetitorSellerCandidateHit_candidateId_externalItemId_our_key"
  ON "product"."CompetitorSellerCandidateHit"("candidateId", "externalItemId", "ourAsin");

CREATE INDEX IF NOT EXISTS "CompetitorScoutSeed_marketplaceKey_lastScoutedAt_idx"
  ON "product"."CompetitorScoutSeed"("marketplaceKey", "lastScoutedAt");

CREATE UNIQUE INDEX IF NOT EXISTS "CompetitorScoutSeed_marketplaceKey_ourAsin_key"
  ON "product"."CompetitorScoutSeed"("marketplaceKey", "ourAsin");

DO $$
BEGIN
  ALTER TABLE "product"."CompetitorSellerCandidate"
    ADD CONSTRAINT "CompetitorSellerCandidate_competitorId_fkey"
    FOREIGN KEY ("competitorId") REFERENCES "product"."Competitor"("id")
    ON DELETE SET NULL ON UPDATE CASCADE;
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER TABLE "product"."CompetitorSellerCandidateHit"
    ADD CONSTRAINT "CompetitorSellerCandidateHit_candidateId_fkey"
    FOREIGN KEY ("candidateId") REFERENCES "product"."CompetitorSellerCandidate"("id")
    ON DELETE CASCADE ON UPDATE CASCADE;
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;
