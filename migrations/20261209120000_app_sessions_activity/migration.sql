-- Cronologia di Inventory (09/12):
-- - AppSession: sessioni d'uso dell'app (chi, da quale dispositivo, da quando a quando);
-- - ActivityEvent: azioni che oggi non hanno un registro con l'autore;
-- - AssemblyOperation.deviceId: dispositivo da cui parte il timer di assemblaggio.
-- Solo tabelle nuove e una colonna nullable: nessun effetto sulle altre app.

-- CreateEnum
CREATE TYPE "inventory"."AppDeviceKind" AS ENUM ('SHARED_TABLET', 'TABLET', 'PHONE', 'DESKTOP');
CREATE TYPE "inventory"."AppSessionStartReason" AS ENUM ('LOGIN', 'TABLET_SWITCH', 'ACTIVITY');
CREATE TYPE "inventory"."AppSessionEndReason" AS ENUM ('LOGOUT', 'TABLET_SWITCH', 'OTHER_LOGIN', 'IDLE');
CREATE TYPE "inventory"."ActivityActorKind" AS ENUM ('USER', 'SYSTEM');

-- AlterTable
ALTER TABLE "inventory"."AssemblyOperation" ADD COLUMN "deviceId" TEXT;

-- CreateTable
CREATE TABLE "inventory"."AppSession" (
    "id" UUID NOT NULL,
    "app" TEXT NOT NULL DEFAULT 'inventory',
    "userId" INTEGER NOT NULL,
    "deviceId" TEXT NOT NULL,
    "deviceKind" "inventory"."AppDeviceKind" NOT NULL DEFAULT 'DESKTOP',
    "deviceLabel" TEXT,
    "startedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "startReason" "inventory"."AppSessionStartReason" NOT NULL DEFAULT 'ACTIVITY',
    "lastSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "endedAt" TIMESTAMPTZ(6),
    "endReason" "inventory"."AppSessionEndReason",
    "lastPath" TEXT,
    "pageViews" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AppSession_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "AppSession_times_check" CHECK ("lastSeenAt" >= "startedAt" AND ("endedAt" IS NULL OR "endedAt" >= "startedAt"))
);

CREATE TABLE "inventory"."ActivityEvent" (
    "id" UUID NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "app" TEXT NOT NULL DEFAULT 'inventory',
    "actorKind" "inventory"."ActivityActorKind" NOT NULL DEFAULT 'USER',
    "actorUserId" INTEGER,
    "actorName" TEXT,
    "sessionId" UUID,
    "deviceId" TEXT,
    "area" TEXT NOT NULL,
    "action" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "entityType" TEXT,
    "entityId" TEXT,
    "entityLabel" TEXT,
    "changes" JSONB,
    "data" JSONB,
    "url" TEXT,

    CONSTRAINT "ActivityEvent_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "AppSession_user_started" ON "inventory"."AppSession"("userId", "startedAt" DESC);
CREATE INDEX "AppSession_device_started" ON "inventory"."AppSession"("deviceId", "startedAt" DESC);
CREATE INDEX "AppSession_started" ON "inventory"."AppSession"("startedAt" DESC);
CREATE INDEX "AppSession_open" ON "inventory"."AppSession"("endedAt", "lastSeenAt");
CREATE INDEX "ActivityEvent_created" ON "inventory"."ActivityEvent"("createdAt" DESC);
CREATE INDEX "ActivityEvent_actor" ON "inventory"."ActivityEvent"("actorUserId", "createdAt" DESC);
CREATE INDEX "ActivityEvent_entity" ON "inventory"."ActivityEvent"("entityType", "entityId", "createdAt" DESC);
CREATE INDEX "ActivityEvent_area" ON "inventory"."ActivityEvent"("area", "createdAt" DESC);

-- AddForeignKey
ALTER TABLE "inventory"."AppSession" ADD CONSTRAINT "AppSession_userId_fkey" FOREIGN KEY ("userId") REFERENCES "public"."User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- RLS: le app si collegano come proprietario (BYPASSRLS); anon e authenticated non vedono nulla.
ALTER TABLE "inventory"."AppSession" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "inventory"."AppSession" FROM anon, authenticated;
ALTER TABLE "inventory"."ActivityEvent" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "inventory"."ActivityEvent" FROM anon, authenticated;
