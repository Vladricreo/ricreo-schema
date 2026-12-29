-- Stima dei tempi di produzione per SKU (Inventory, 29/12/2026): interruttore a tre posizioni.
-- 'OFF' | 'SHOW' | 'ACTIVE'. Senza riga l'app usa 'SHOW' (si vede, non decide): nessuna riga da inserire.
-- In un file a parte: un valore nuovo di un enum non si può usare nella transazione che lo crea.
ALTER TYPE "inventory"."SettingsName" ADD VALUE IF NOT EXISTS 'PRODUCTION_LEAD_TIME_MODE';
