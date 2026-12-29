-- «Livella il piatto a ogni stampa» per stampante [utente 29/12]. Gli avvii dalla coda livellano
-- sempre sulle stampanti segnate; le altre restano in «auto» (R-207). Progetto:
-- docs/superpowers/specs/2026-12-29-livellamento-per-stampante-design.md (repo Print Farm).
-- Da applicare PRIMA del deploy di client e backend: il client Prisma legge la colonna.

-- Printer è scritta di continuo dalla telemetria: meglio rinunciare che mettere in coda le scritture.
SET LOCAL lock_timeout = '3s';

ALTER TABLE "print-farm"."Printer"
  ADD COLUMN IF NOT EXISTS "bedLevelingEveryPrint" BOOLEAN NOT NULL DEFAULT false;
