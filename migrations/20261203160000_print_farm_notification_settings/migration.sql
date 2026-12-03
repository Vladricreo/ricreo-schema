-- Impostazioni notifiche Print Farm per utente (03/12, R-371):
-- livello di severità separato per la push, pausa e orari di silenzio.
-- Colonna con default, una tabella nuova: nessun effetto sulle altre app.

-- AlterTable
ALTER TABLE "print-farm"."PrintFarmNotificationPreference"
    ADD COLUMN "pushMinSeverity" "print-farm"."PrintFarmNotificationSeverity" NOT NULL DEFAULT 'INFO';

-- Fino a oggi la push seguiva anche `enabled` e `minSeverity`: si conserva il comportamento.
UPDATE "print-farm"."PrintFarmNotificationPreference"
   SET "pushMinSeverity" = "minSeverity",
       "push" = "push" AND "enabled";

-- CreateTable
CREATE TABLE "print-farm"."PrintFarmNotificationSettings" (
    "userId" INTEGER NOT NULL,
    "pausedUntil" TIMESTAMPTZ(6),
    "quietHoursEnabled" BOOLEAN NOT NULL DEFAULT false,
    "quietStartMinute" INTEGER NOT NULL DEFAULT 1260,
    "quietEndMinute" INTEGER NOT NULL DEFAULT 420,
    "quietDays" INTEGER[] DEFAULT ARRAY[0, 1, 2, 3, 4, 5, 6]::INTEGER[],
    "timeZone" TEXT NOT NULL DEFAULT 'Europe/Rome',
    "criticalOverridesQuiet" BOOLEAN NOT NULL DEFAULT true,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "PrintFarmNotificationSettings_pkey" PRIMARY KEY ("userId"),
    CONSTRAINT "PrintFarmNotificationSettings_quiet_minutes_check"
        CHECK ("quietStartMinute" BETWEEN 0 AND 1439 AND "quietEndMinute" BETWEEN 0 AND 1439)
);

-- AddForeignKey
ALTER TABLE "print-farm"."PrintFarmNotificationSettings" ADD CONSTRAINT "PrintFarmNotificationSettings_userId_fkey" FOREIGN KEY ("userId") REFERENCES "public"."User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
