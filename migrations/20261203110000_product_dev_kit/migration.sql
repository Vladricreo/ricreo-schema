-- Sviluppo prodotti: corredi del prodotto (03/12).
--
-- `ProductDevItem.kit` tiene l'elenco dei corredi segnati nella scheda di sviluppo:
-- [{ id, name, quantity, itemId }]. `itemId` punta a inventory."Item" quando il corredo
-- è scelto dall'inventario (solo lettura, nessuna foreign key: l'inventario non si tocca),
-- null quando è scritto a mano. È un promemoria: non crea componenti né distinte.
--
-- Solo schema `product`, una colonna nuova con default. Idempotente e additiva.

ALTER TABLE "product"."ProductDevItem"
  ADD COLUMN IF NOT EXISTS "kit" JSONB NOT NULL DEFAULT '[]';
