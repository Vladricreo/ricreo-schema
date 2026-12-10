-- Print Farm (10/12): tempo passato su ogni pagina, dal battito degli accessi.
-- Una riga per tratto continuo su una pagina (pagina, persona, dispositivo).
-- Solo tabella nuova: nessun effetto sulle altre app. Nessuna FK su userId (come ActivityEvent).

-- CreateTable
CREATE TABLE "inventory"."AppPageVisit" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "app" TEXT NOT NULL DEFAULT 'print-farm',
    "userId" INTEGER NOT NULL,
    "deviceId" TEXT NOT NULL,
    "accessId" UUID,
    "path" TEXT NOT NULL,
    "startedAt" TIMESTAMPTZ(6) NOT NULL,
    "lastSeenAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "AppPageVisit_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "AppPageVisit_user_started" ON "inventory"."AppPageVisit"("userId", "startedAt" DESC);
CREATE INDEX "AppPageVisit_device_last" ON "inventory"."AppPageVisit"("deviceId", "lastSeenAt" DESC);
CREATE INDEX "AppPageVisit_last" ON "inventory"."AppPageVisit"("lastSeenAt");

-- RLS: le app si collegano come proprietario (BYPASSRLS); anon e authenticated non vedono nulla.
ALTER TABLE "inventory"."AppPageVisit" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "inventory"."AppPageVisit" FROM anon, authenticated;
