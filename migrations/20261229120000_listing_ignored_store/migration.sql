-- SKU non venduto in un solo paese (Product Console, 29/12/2026): quello SKU esce da avvisi,
-- notifiche, code problema e catalogo di quello store. «Dismetti» (tutti i paesi) non cambia.
-- Solo un'aggiunta: una tabella nuova in "product". Nessun dato esistente cambia.
-- La legge e la scrive solo Product Console.

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."ListingIgnoredStore" (
    "id" TEXT NOT NULL,
    "channel" "product"."StoreChannel" NOT NULL,
    "storeKey" TEXT NOT NULL,
    "sku" TEXT NOT NULL,
    "reason" TEXT,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "ListingIgnoredStore_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX IF NOT EXISTS "ListingIgnoredStore_sku_store" ON "product"."ListingIgnoredStore"("sku", "channel", "storeKey");

-- Letta solo via Prisma (postgres, proprietario): RLS senza policy chiude l'accesso anon.
ALTER TABLE "product"."ListingIgnoredStore" ENABLE ROW LEVEL SECURITY;
