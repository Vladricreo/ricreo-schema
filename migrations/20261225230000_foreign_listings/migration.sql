-- Listing esteri (Qualità › Listing esteri, 26/12/2026): testi, errori di significato, parole
-- chiave e proposte per scheda × paese (Amazon) o × lingua (Shopify), più la coda dei lavori.
-- Solo aggiunte: due tabelle nuove in "product". Nessun dato esistente cambia.
-- Le legge e le scrive solo Product Console.

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."ForeignListing" (
    "id" TEXT NOT NULL,
    "channel" "product"."StoreChannel" NOT NULL,
    "storeKey" TEXT NOT NULL,
    "language" TEXT NOT NULL,
    "countryCode" TEXT NOT NULL,
    "ref" TEXT NOT NULL,
    "skus" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "isBuyable" BOOLEAN NOT NULL DEFAULT false,
    "title" TEXT NOT NULL DEFAULT '',
    "ownFields" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "warnings" JSONB NOT NULL DEFAULT '[]',
    "checkedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "state" TEXT NOT NULL DEFAULT 'TODO',
    "analysis" JSONB,
    "proposal" JSONB,
    "sourceHash" TEXT,
    "analyzedAt" TIMESTAMPTZ(6),
    "previousTexts" JSONB,
    "publishedTexts" JSONB,
    "publishedAt" TIMESTAMPTZ(6),
    "publishedByUserId" INTEGER,
    "pointInTimeId" TEXT,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "ForeignListing_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."ForeignListingJob" (
    "id" TEXT NOT NULL,
    "channel" "product"."StoreChannel" NOT NULL DEFAULT 'AMAZON',
    "kind" TEXT NOT NULL,
    "ref" TEXT,
    "status" TEXT NOT NULL DEFAULT 'pending',
    "step" TEXT,
    "progress" INTEGER NOT NULL DEFAULT 0,
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "error" TEXT,
    "model" TEXT,
    "inputTokens" INTEGER,
    "cachedInputTokens" INTEGER,
    "outputTokens" INTEGER,
    "reasoningTokens" INTEGER,
    "costUsd" DOUBLE PRECISION,
    "costEur" DOUBLE PRECISION,
    "createdByUserId" INTEGER,
    "startedAt" TIMESTAMPTZ(6),
    "completedAt" TIMESTAMPTZ(6),
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "ForeignListingJob_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX IF NOT EXISTS "ForeignListing_ref_idx" ON "product"."ForeignListing"("ref");

-- CreateIndex
CREATE INDEX IF NOT EXISTS "ForeignListing_channel_state_idx" ON "product"."ForeignListing"("channel", "state");

-- CreateIndex
CREATE UNIQUE INDEX IF NOT EXISTS "ForeignListing_channel_storeKey_language_ref_key" ON "product"."ForeignListing"("channel", "storeKey", "language", "ref");

-- CreateIndex
CREATE INDEX IF NOT EXISTS "ForeignListingJob_status_createdAt_idx" ON "product"."ForeignListingJob"("status", "createdAt");

-- CreateIndex
CREATE INDEX IF NOT EXISTS "ForeignListingJob_channel_ref_createdAt_idx" ON "product"."ForeignListingJob"("channel", "ref", "createdAt" DESC);

-- Lette solo via Prisma (postgres, proprietario): RLS senza policy chiude l'accesso anon.
ALTER TABLE "product"."ForeignListing" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "product"."ForeignListingJob" ENABLE ROW LEVEL SECURITY;
