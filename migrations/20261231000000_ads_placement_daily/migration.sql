-- Ads (31/12/2026): risultati di Amazon Ads divisi per posizionamento, per sapere quanta
-- spesa e quante vendite arrivano dagli annunci mostrati fuori da Amazon.
-- Solo aggiunte: una tabella nuova in "product". Nessun dato esistente cambia.
-- La legge e la scrive solo Product Console.

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."AdsPlacementDaily" (
    "id" TEXT NOT NULL,
    "accountId" TEXT NOT NULL,
    "campaignId" TEXT NOT NULL,
    "placement" TEXT NOT NULL,
    "day" DATE NOT NULL,
    "impressions" INTEGER NOT NULL DEFAULT 0,
    "clicks" INTEGER NOT NULL DEFAULT 0,
    "cost" DECIMAL(14,4) NOT NULL DEFAULT 0,
    "orders" DECIMAL(12,2) NOT NULL DEFAULT 0,
    "units" DECIMAL(12,2) NOT NULL DEFAULT 0,
    "sales" DECIMAL(14,4) NOT NULL DEFAULT 0,

    CONSTRAINT "AdsPlacementDaily_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX IF NOT EXISTS "AdsPlacementDaily_accountId_campaignId_placement_day_key"
    ON "product"."AdsPlacementDaily"("accountId", "campaignId", "placement", "day");
CREATE INDEX IF NOT EXISTS "AdsPlacementDaily_accountId_day_idx"
    ON "product"."AdsPlacementDaily"("accountId", "day");

ALTER TABLE "product"."AdsPlacementDaily" DROP CONSTRAINT IF EXISTS "AdsPlacementDaily_accountId_fkey";
ALTER TABLE "product"."AdsPlacementDaily" ADD CONSTRAINT "AdsPlacementDaily_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "product"."AdsAccount"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Letta solo via Prisma (postgres, proprietario): RLS senza policy chiude l'accesso anon.
ALTER TABLE "product"."AdsPlacementDaily" ENABLE ROW LEVEL SECURITY;
