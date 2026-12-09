-- Cronologia del Print Farm (10/12), sulle tabelle condivise di Inventory (migrazione 20261209120000):
-- - nuovi tipi di dispositivo e di autore (tablet kiosk, voce, slicer);
-- - ActivityEvent: stampante, esito, errore, origine e chiave di idempotenza;
-- - AppDevice: anagrafica dei dispositivi (cookie) con gli id dei canali kiosk, voce e slicer.
-- Solo aggiunte: nulla di quello che ha creato Inventory cambia, le sue pagine filtrano app = 'inventory'.

-- AlterEnum
ALTER TYPE "inventory"."AppDeviceKind" ADD VALUE IF NOT EXISTS 'KIOSK';
ALTER TYPE "inventory"."AppDeviceKind" ADD VALUE IF NOT EXISTS 'VOICE';
ALTER TYPE "inventory"."AppDeviceKind" ADD VALUE IF NOT EXISTS 'SLICER';
ALTER TYPE "inventory"."ActivityActorKind" ADD VALUE IF NOT EXISTS 'KIOSK';
ALTER TYPE "inventory"."ActivityActorKind" ADD VALUE IF NOT EXISTS 'VOICE';
ALTER TYPE "inventory"."ActivityActorKind" ADD VALUE IF NOT EXISTS 'SLICER';

-- AlterTable
ALTER TABLE "inventory"."ActivityEvent" ADD COLUMN "printerId" UUID;
ALTER TABLE "inventory"."ActivityEvent" ADD COLUMN "ok" BOOLEAN NOT NULL DEFAULT true;
ALTER TABLE "inventory"."ActivityEvent" ADD COLUMN "error" TEXT;
ALTER TABLE "inventory"."ActivityEvent" ADD COLUMN "source" VARCHAR(16);
ALTER TABLE "inventory"."ActivityEvent" ADD COLUMN "eventKey" TEXT;

-- CreateTable
CREATE TABLE "inventory"."AppDevice" (
    "id" TEXT NOT NULL,
    "app" TEXT NOT NULL DEFAULT 'print-farm',
    "name" TEXT,
    "kind" "inventory"."AppDeviceKind" NOT NULL DEFAULT 'DESKTOP',
    "userAgent" TEXT,
    "voiceDeviceId" TEXT,
    "kioskDeviceId" TEXT,
    "slicerDeviceId" TEXT,
    "firstSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "lastSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AppDevice_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "ActivityEvent_eventKey_key" ON "inventory"."ActivityEvent"("eventKey");
CREATE INDEX "ActivityEvent_printer" ON "inventory"."ActivityEvent"("printerId", "createdAt" DESC);
CREATE INDEX "ActivityEvent_session" ON "inventory"."ActivityEvent"("sessionId");
CREATE UNIQUE INDEX "AppDevice_voiceDeviceId_key" ON "inventory"."AppDevice"("voiceDeviceId");
CREATE UNIQUE INDEX "AppDevice_kioskDeviceId_key" ON "inventory"."AppDevice"("kioskDeviceId");
CREATE UNIQUE INDEX "AppDevice_slicerDeviceId_key" ON "inventory"."AppDevice"("slicerDeviceId");

-- RLS: come le altre tabelle della cronologia, anon e authenticated non vedono nulla.
ALTER TABLE "inventory"."AppDevice" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "inventory"."AppDevice" FROM anon, authenticated;
