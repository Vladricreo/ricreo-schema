-- Indici per le letture più frequenti della Print Farm (audit 09/12).
-- Solo indici nuovi su tabelle piccole (7k-27k righe): lock brevissimo.

-- Errori aperti per stampante: la dashboard Produzione e la chiusura dei log
-- leggevano tutta la tabella a ogni chiamata (68k scansioni complete in 13 giorni).
-- Parziale: in Prisma non si dichiara, resta solo qui.
CREATE INDEX IF NOT EXISTS "PrinterLogs_printerId_occurredAt_open_idx"
  ON "print-farm"."PrinterLogs" ("printerId", "occurredAt" DESC)
  WHERE "fixedAt" IS NULL;

-- Finestre «ultimi N giorni» su PrintRun (Validazione dati, panoramica).
CREATE INDEX IF NOT EXISTS "PrintRun_finishedAt_idx"
  ON "print-farm"."PrintRun" ("finishedAt");

-- Ultimi montaggi di una bobina (`spoolId IN (...) ORDER BY loadedAt DESC`).
CREATE INDEX IF NOT EXISTS "PrinterFilamentLoad_spoolId_loadedAt_idx"
  ON "print-farm"."PrinterFilamentLoad" ("spoolId", "loadedAt" DESC);
