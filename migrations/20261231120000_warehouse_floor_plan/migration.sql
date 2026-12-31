-- Piantina 3D del magazzino (Inventory, 31/12/2026): una sola riga (`id` = 'main') con stanza,
-- posizioni di scaffali e arredi in JSON, e un numero di versione perché due salvataggi non si
-- sovrascrivano. Progetto in Ricreo-Inventory docs/superpowers/specs/2026-12-31-magazzino-3d-design.md.
-- Solo aggiunte: nessuna tabella esistente cambia, nessun dato viene modificato. File, posizioni
-- nella fila e corridoi (usati da Print Farm) non sono qui.

-- CreateTable
CREATE TABLE IF NOT EXISTS "inventory"."WarehouseFloorPlan" (
    "id" TEXT NOT NULL DEFAULT 'main',
    "data" JSONB NOT NULL,
    "version" INTEGER NOT NULL DEFAULT 1,
    "updatedById" INTEGER,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "WarehouseFloorPlan_pkey" PRIMARY KEY ("id")
);

-- Letta solo via Prisma: RLS senza policy chiude l'accesso anon.
ALTER TABLE "inventory"."WarehouseFloorPlan" ENABLE ROW LEVEL SECURITY;
