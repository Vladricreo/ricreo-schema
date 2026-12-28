-- Qualità › Diagnosi listing (28/12/2026): concorrenti scelti o scartati per ogni nostra pagina
-- Amazon, paese per paese. Solo un'aggiunta: una tabella nuova in "product".
-- Nessun dato esistente cambia. La legge e la scrive solo Product Console.

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."ListingDiagnosisCompetitor" (
    "id" TEXT NOT NULL,
    "storeKey" TEXT NOT NULL,
    "ourAsin" TEXT NOT NULL,
    "asin" TEXT NOT NULL,
    "title" TEXT NOT NULL DEFAULT '',
    "brand" TEXT,
    "imageUrl" TEXT,
    "state" TEXT NOT NULL DEFAULT 'KEPT',
    "query" TEXT NOT NULL DEFAULT '',
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "ListingDiagnosisCompetitor_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX IF NOT EXISTS "ListingDiagnosisCompetitor_storeKey_ourAsin_asin_key" ON "product"."ListingDiagnosisCompetitor"("storeKey", "ourAsin", "asin");

-- Letta solo via Prisma (postgres, proprietario): RLS senza policy chiude l'accesso anon.
ALTER TABLE "product"."ListingDiagnosisCompetitor" ENABLE ROW LEVEL SECURITY;
