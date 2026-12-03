-- Impostazioni notifiche per utente (Inventory, 03/12):
-- livello minimo di priorità per campanella e push su ogni categoria,
-- pausa, orari di silenzio e push delle Attività in una riga per utente.
-- Solo colonne con default e una tabella nuova: nessun effetto sulle altre app.

-- AlterTable
ALTER TABLE "public"."NotificationPreference"
    ADD COLUMN "inAppMinPriority" "public"."NotificationPriority" NOT NULL DEFAULT 'BASE',
    ADD COLUMN "pushMinPriority" "public"."NotificationPriority" NOT NULL DEFAULT 'BASE';

-- CreateTable
CREATE TABLE "public"."NotificationSettings" (
    "userId" INTEGER NOT NULL,
    "pausedUntil" TIMESTAMPTZ(6),
    "quietHoursEnabled" BOOLEAN NOT NULL DEFAULT false,
    "quietStartMinute" INTEGER NOT NULL DEFAULT 1260,
    "quietEndMinute" INTEGER NOT NULL DEFAULT 420,
    "quietDays" INTEGER[] DEFAULT ARRAY[0, 1, 2, 3, 4, 5, 6]::INTEGER[],
    "timeZone" TEXT NOT NULL DEFAULT 'Europe/Rome',
    "criticalOverridesQuiet" BOOLEAN NOT NULL DEFAULT true,
    "attivitaPushMuted" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "NotificationSettings_pkey" PRIMARY KEY ("userId"),
    CONSTRAINT "NotificationSettings_quiet_minutes_check"
        CHECK ("quietStartMinute" BETWEEN 0 AND 1439 AND "quietEndMinute" BETWEEN 0 AND 1439)
);

-- AddForeignKey
ALTER TABLE "public"."NotificationSettings" ADD CONSTRAINT "NotificationSettings_userId_fkey" FOREIGN KEY ("userId") REFERENCES "public"."User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
