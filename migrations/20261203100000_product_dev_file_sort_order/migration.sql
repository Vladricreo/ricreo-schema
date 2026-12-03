-- Sviluppo prodotti: ordine delle foto scelto a mano (03/12).
--
-- Finora foto e file di un prodotto si vedevano nell'ordine di caricamento.
-- `ProductDevFile.sortOrder` tiene la posizione scelta trascinando le miniature;
-- a parità (tutte le righe esistenti partono da 0) vale ancora la data di caricamento,
-- quindi l'ordine di oggi non cambia finché qualcuno non riordina.
--
-- Solo schema `product`, una colonna nuova con default. Idempotente e additiva.

ALTER TABLE "product"."ProductDevFile"
  ADD COLUMN IF NOT EXISTS "sortOrder" DOUBLE PRECISION NOT NULL DEFAULT 0;
