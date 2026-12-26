-- Titoli Amazon entro 75 caratteri (Qualità › Titoli Amazon, 26/12/2026): testo di oggi, testo
-- nuovo da confermare e testo di prima, da poter rimettere, per pagina (ASIN) e paese.
-- Solo un'aggiunta: una tabella nuova in "product". Nessun dato esistente cambia.
-- La legge e la scrive solo Product Console.

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."AmazonListingTitle" (
    "id" TEXT NOT NULL,
    "storeKey" TEXT NOT NULL,
    "asin" TEXT NOT NULL,
    "skus" JSONB NOT NULL DEFAULT '[]',
    "shownTitle" TEXT NOT NULL DEFAULT '',
    "brand" TEXT NOT NULL DEFAULT '',
    "isBuyable" BOOLEAN NOT NULL DEFAULT false,
    "hasTitleError" BOOLEAN NOT NULL DEFAULT false,
    "checkedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "state" TEXT NOT NULL DEFAULT 'TODO',
    "title" TEXT NOT NULL DEFAULT '',
    "highlights" TEXT NOT NULL DEFAULT '',
    "preparedAt" TIMESTAMPTZ(6),
    "previous" JSONB,
    "writtenAt" TIMESTAMPTZ(6),
    "isWriteOpen" BOOLEAN NOT NULL DEFAULT false,
    "sentAt" TIMESTAMPTZ(6),
    "sentByUserId" INTEGER,
    "pointInTimeId" TEXT,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "AmazonListingTitle_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX IF NOT EXISTS "AmazonListingTitle_storeKey_asin_key" ON "product"."AmazonListingTitle"("storeKey", "asin");

-- Letta solo via Prisma (postgres, proprietario): RLS senza policy chiude l'accesso anon.
ALTER TABLE "product"."AmazonListingTitle" ENABLE ROW LEVEL SECURITY;
