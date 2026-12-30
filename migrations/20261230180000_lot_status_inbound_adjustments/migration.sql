-- S-526 (30/12/2026): lo stato del lotto conta le rettifiche anche per gli ingressi.
--
-- Prima `update_stock_cache` (AFTER INSERT su Movement) ricalcolava OPEN/CLOSED con
-- i soli movimenti, senza `InventoryLotAdjustment` (R-247). Su un lotto con saldo
-- dei movimenti <= 0 ma residuo positivo grazie alle rettifiche, un ingresso
-- (RIMBORSO_USO, CORRECTION_UP, RESO_IN, PRODUZIONE, ACQUISTO,
-- RIMBORSO_PRODUZIONE) o un movimento di fase (STAGE_IN / STAGE_OUT) lo metteva
-- CLOSED pur pieno, e il FIFO, che legge solo i lotti OPEN, non lo vedeva più.
-- Per le uscite non succedeva: dopo gira `cover_negative_lot`, che chiama
-- `refresh_lot_status`; per gli altri tipi esce subito.
--
-- Ora il trigger chiama `inventory.refresh_lot_status`: stesso calcolo di vista,
-- FIFO, copertura e cancellazioni. Cambia SOLO il blocco dello stato del lotto.
-- Giacenze (Item / ProductPart / Sku / AssemblyStage), date del lotto e stato
-- finale dopo un'uscita restano identici. Nessun dato viene modificato.
-- Sorgente: `client/prisma/custom_migrations/sql/stock_views_and_triggers.sql`
-- (Ricreo-Inventory).

CREATE OR REPLACE FUNCTION inventory.update_stock_cache()
RETURNS TRIGGER AS $$
DECLARE
  v_delta INT;
  v_is_positive BOOLEAN;
  v_sku_delta INT;
BEGIN
  -- Determina se il movimento è positivo o negativo
  v_is_positive := NEW.type IN ('PRODUZIONE', 'ACQUISTO', 'RIMBORSO_PRODUZIONE', 'RIMBORSO_USO', 'CORRECTION_UP', 'STAGE_IN', 'RESO_IN');
  v_delta := CASE WHEN v_is_positive THEN NEW.quantity ELSE -NEW.quantity END;

  -- ========================================
  -- Aggiorna Item.inStock
  -- ========================================
  IF NEW."itemId" IS NOT NULL THEN
    UPDATE inventory."Item" 
    SET "inStock" = GREATEST(0, "inStock" + v_delta)
    WHERE id = NEW."itemId";
  END IF;
  
  -- ========================================
  -- Aggiorna AssemblyStage.instock
  -- ========================================
  IF NEW."assemblyStageId" IS NOT NULL THEN
    -- Deve restare allineato a `v_assembly_stage_stock`, altrimenti
    -- `reconcile_all_stock()` sovrascrive il valore in cache.
    -- TRASH scarica il WIP scartato; CORRECTION_* applica le rettifiche di fase.
    UPDATE inventory."AssemblyStage" 
    -- Nota: `instock` può essere NULL su righe legacy; GREATEST(0, NULL) => NULL.
    -- Usiamo COALESCE per garantire aggiornamenti corretti.
    SET instock = GREATEST(0, COALESCE(instock, 0) + (
      CASE 
        WHEN NEW.type = 'STAGE_IN' THEN NEW.quantity
        WHEN NEW.type = 'STAGE_OUT' THEN -NEW.quantity
        WHEN NEW.type = 'TRASH' THEN -NEW.quantity
        WHEN NEW.type = 'CORRECTION_UP' THEN NEW.quantity
        WHEN NEW.type = 'CORRECTION_DOWN' THEN -NEW.quantity
        ELSE 0
      END
    ))
    WHERE id = NEW."assemblyStageId";
  END IF;
  
  -- ========================================
  -- Aggiorna ProductPart.inStock
  -- ========================================
  -- Nessun GREATEST(0, ...): con il limite a 0 un'uscita oltre la giacenza
  -- veniva "persa" e il rientro successivo gonfiava `inStock` rispetto ai
  -- movimenti. La differenza compariva come parti loose inesistenti
  -- (loose = inStock - quantità in odette). Resta allineato a
  -- `v_product_part_stock` e a `reconcile_all_stock()`, che non limitano.
  IF NEW."productPartId" IS NOT NULL THEN
    UPDATE inventory."ProductPart"
    SET "inStock" = "inStock" + v_delta
    WHERE id = NEW."productPartId";
  END IF;
  
  -- ========================================
  -- Aggiorna Sku.currentStock
  -- ========================================
  -- I movimenti di un articolo o di una parte portano lo SKU solo come contesto
  -- (es. RIMBORSO_USO della scatola di una spedizione): non toccano lo stock SKU.
  IF NEW."skuId" IS NOT NULL AND NEW."itemId" IS NULL AND NEW."productPartId" IS NULL THEN
    -- Per coerenza con v_sku_stock: i movimenti STAGE_IN/STAGE_OUT (WIP) non devono impattare lo stock SKU,
    -- anche se hanno skuId valorizzato.
    v_sku_delta := CASE
      WHEN NEW.type IN ('PRODUZIONE', 'ACQUISTO', 'RIMBORSO_PRODUZIONE', 'RIMBORSO_USO', 'CORRECTION_UP', 'RESO_IN') THEN NEW.quantity
      WHEN NEW.type IN ('VENDITA', 'TRASH', 'CORRECTION_DOWN') THEN -NEW.quantity
      ELSE 0
    END;

    -- Nessun GREATEST(0, ...) (come per ProductPart): un'uscita oltre la giacenza
    -- (es. scatole FBA spedite prima della PRODUZIONE) veniva "persa" e il carico
    -- successivo creava stock fantasma. Resta allineato a `v_sku_stock`.
    IF v_sku_delta != 0 THEN
    UPDATE inventory."Sku"
      SET "currentStock" = COALESCE("currentStock", 0) + v_sku_delta
      WHERE id = NEW."skuId";
    END IF;
  END IF;
  
  -- ========================================
  -- NOTA: OdetteContent.quantity viene gestito manualmente nel codice applicativo
  -- per permettere create/delete delle righe (il trigger non può farlo).
  -- In futuro si potrebbe migrare a trigger-based con cleanup separato.
  -- ========================================

  -- ========================================
  -- InventoryLot (ISO 9001): date + chiusura automatica
  -- - manufacturedAt: prima PRODUZIONE (rilascio prodotto finito / parte prodotta)
  -- - receivedAt: primo ACQUISTO
  -- - status CLOSED quando lo stock tracciabile del lotto è esaurito
  --   (STAGE_IN/STAGE_OUT sono WIP e non contano per OPEN/CLOSED)
  -- ========================================
  IF NEW."lotId" IS NOT NULL THEN
    IF NEW.type = 'PRODUZIONE' THEN
      UPDATE inventory."InventoryLot"
      SET "manufacturedAt" = COALESCE("manufacturedAt", NEW.date),
          "updatedAt" = NOW()
      WHERE id = NEW."lotId";
    END IF;

    IF NEW.type = 'ACQUISTO' THEN
      UPDATE inventory."InventoryLot"
      SET "receivedAt" = COALESCE("receivedAt", NEW.date),
          "updatedAt" = NOW()
      WHERE id = NEW."lotId";
    END IF;

    -- Stato OPEN/CLOSED: stesso calcolo di vista, FIFO e copertura automatica
    -- (`lot_stockable_quantity`, con le rettifiche `InventoryLotAdjustment`).
    -- Prima contava solo i movimenti: un ingresso su un lotto pieno per rettifica
    -- lo chiudeva e il prelievo non lo vedeva più (S-526, 30/12/2026).
    PERFORM inventory.refresh_lot_status(NEW."lotId");
  END IF;
  
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
