-- Ponte B2B fase 1 (14/12/2026): gli ordini del sito B2B entrano in produzione.
-- Nuove corsie e provenienza data, riferimento esterno idempotente sull'ordine,
-- collegamenti sito -> prodotto, coda «da preparare» e stato della ponte.
-- Solo aggiunte: nessun effetto sulle righe esistenti.

-- AlterEnum
ALTER TYPE "inventory"."ProductOrderLane" ADD VALUE IF NOT EXISTS 'B2B';
ALTER TYPE "inventory"."ProductOrderLane" ADD VALUE IF NOT EXISTS 'RIVIA_SU_RICHIESTA';
ALTER TYPE "inventory"."ProductOrderDueDateOrigin" ADD VALUE IF NOT EXISTS 'B2B_PROMESSA';

-- CreateEnum
CREATE TYPE "inventory"."B2bLinkKind" AS ENUM ('RIMO_PARTE', 'RIVIA_VERSIONE');

-- AlterTable
ALTER TABLE "inventory"."ProductOrder"
  ADD COLUMN "externalRef" TEXT,
  ADD COLUMN "basePriority" INTEGER;

-- CreateIndex
CREATE UNIQUE INDEX "ProductOrder_externalRef_key" ON "inventory"."ProductOrder"("externalRef");

-- CreateTable
CREATE TABLE "inventory"."B2bLink" (
    "id" UUID NOT NULL,
    "kind" "inventory"."B2bLinkKind" NOT NULL,
    "externalId" TEXT NOT NULL,
    "productId" UUID NOT NULL,
    "createdById" INTEGER NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "B2bLink_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "inventory"."B2bPending" (
    "externalRef" TEXT NOT NULL,
    "kind" "inventory"."B2bLinkKind" NOT NULL,
    "externalId" TEXT,
    "payload" JSONB NOT NULL,
    "reason" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "resolvedAt" TIMESTAMPTZ(6),

    CONSTRAINT "B2bPending_pkey" PRIMARY KEY ("externalRef")
);

-- CreateTable
CREATE TABLE "inventory"."B2bBridgeState" (
    "key" TEXT NOT NULL,
    "cursor" TIMESTAMPTZ(6) NOT NULL,
    "failures" INTEGER NOT NULL DEFAULT 0,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "B2bBridgeState_pkey" PRIMARY KEY ("key")
);

-- CreateIndex
CREATE UNIQUE INDEX "B2bLink_kind_externalId_key" ON "inventory"."B2bLink"("kind", "externalId");
CREATE INDEX "B2bLink_productId_idx" ON "inventory"."B2bLink"("productId");
CREATE INDEX "B2bPending_resolvedAt_idx" ON "inventory"."B2bPending"("resolvedAt");

-- AddForeignKey
ALTER TABLE "inventory"."B2bLink" ADD CONSTRAINT "B2bLink_productId_fkey"
  FOREIGN KEY ("productId") REFERENCES "inventory"."Product"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "inventory"."B2bLink" ADD CONSTRAINT "B2bLink_createdById_fkey"
  FOREIGN KEY ("createdById") REFERENCES "public"."User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- RLS: le app si collegano come proprietario (BYPASSRLS); anon e authenticated non vedono nulla.
ALTER TABLE "inventory"."B2bLink" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "inventory"."B2bPending" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "inventory"."B2bBridgeState" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "inventory"."B2bLink" FROM anon, authenticated;
REVOKE ALL ON "inventory"."B2bPending" FROM anon, authenticated;
REVOKE ALL ON "inventory"."B2bBridgeState" FROM anon, authenticated;
