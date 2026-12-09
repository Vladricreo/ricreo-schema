-- Audit prestazioni 09/12/2026: indice su AmazonSalesData(date), dichiarato in sales.prisma.
-- Serve alle finestre per data della dashboard (vendite per giorno e per SKU) e, quando il codice
-- legge l'ultima data con ORDER BY date DESC LIMIT 1 invece di aggregate _max, a quella lettura.
-- La data non cambia negli upsert: gli aggiornamenti restano HOT.
-- Una sola istruzione per file: CREATE INDEX CONCURRENTLY non blocca le scritture e non può
-- stare in una transazione. Se si interrompe lascia un indice INVALID: in quel caso va tolto
-- a mano (DROP INDEX CONCURRENTLY) prima di riapplicare.
CREATE INDEX CONCURRENTLY IF NOT EXISTS "AmazonSalesData_date_idx" ON "inventory"."AmazonSalesData" ("date");
