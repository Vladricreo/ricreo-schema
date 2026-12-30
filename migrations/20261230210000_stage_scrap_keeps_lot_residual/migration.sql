-- S-528 (30/12/2026): gli scarti di pezzi in fase non toccano il residuo dei lotti.
--
-- Un TRASH con `assemblyStageId` e senza SKU, articolo o parte scarta pezzi mai
-- entrati a stock: scala il WIP della fase, non `Sku.currentStock`. Però
-- `lot_stockable_quantity()` lo sottraeva dal lotto del movimento, e quel lotto perdeva
-- pezzi che lo stock ha ancora. Succedeva sia sul lotto finito di un altro ordine sia su
-- quello dell'ordine stesso, perché PRODUZIONE conta già solo i pezzi buoni; se il lotto
-- non bastava, la copertura automatica (R-247) toglieva il resto agli altri lotti.
--
-- 1) `lot_stockable_quantity()` ignora questi scarti.
-- 2) `cover_negative_lot()` non copre questi scarti. Il resto è identico a
--    20261117020000 (R-249).
-- 3) Scarti già registrati:
--    a) il movimento passa al lotto dei pezzi in fase (ultimo STAGE_IN dello stesso
--       ordine nella stessa fase), come fa ora l'app: il residuo con i pezzi in fase
--       (`v_inventory_lot_remaining`) torna giusto su tutti e due i lotti. Il lotto
--       scritto all'origine resta nella rettifica del punto b) o, per gli scarti
--       successivi, nel diario (`AssemblyJournalEntry.payload`);
--    b) gli scarti precedenti al riallineamento del 16/11 erano già assorbiti dalle
--       rettifiche REALIGN: una rettifica contraria, legata al movimento, lascia il
--       residuo com'è;
--    c) quelli successivi restituiscono i pezzi al lotto a cui erano stati tolti.
-- Giacenze (`currentStock`, `inStock`, `instock`) e quantità dei movimenti invariate.
-- Richiede 20261230180000 (stato del lotto da `refresh_lot_status`).

CREATE OR REPLACE FUNCTION "inventory".lot_stockable_quantity(p_lot UUID)
RETURNS INTEGER
LANGUAGE sql
STABLE
AS $$
  SELECT (
    (CASE WHEN EXISTS (
       SELECT 1 FROM inventory."Movement" mi
        WHERE mi."lotId" = p_lot
          AND mi.type IN ('PRODUZIONE','ACQUISTO','RIMBORSO_PRODUZIONE','RIMBORSO_USO','CORRECTION_UP','RESO_IN')
     ) THEN 0 ELSE COALESCE((SELECT l."initialQuantity" FROM inventory."InventoryLot" l WHERE l.id = p_lot), 0) END)
    + COALESCE((
        SELECT SUM(CASE
          WHEN m.type IN ('PRODUZIONE','ACQUISTO','RIMBORSO_PRODUZIONE','RIMBORSO_USO','CORRECTION_UP','RESO_IN') THEN m.quantity
          -- Scarto di pezzi in fase: mai entrati a stock (S-528).
          WHEN m.type = 'TRASH' AND m."assemblyStageId" IS NOT NULL
               AND m."skuId" IS NULL AND m."itemId" IS NULL AND m."productPartId" IS NULL THEN 0
          WHEN m.type IN ('USO','TRASH','VENDITA','CORRECTION_DOWN') THEN -m.quantity
          ELSE 0 END)
        FROM inventory."Movement" m WHERE m."lotId" = p_lot), 0)
    + COALESCE((SELECT SUM(a.quantity) FROM inventory."InventoryLotAdjustment" a WHERE a."lotId" = p_lot), 0)
  )::int;
$$;

CREATE OR REPLACE FUNCTION "inventory".cover_negative_lot()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
  v_lot inventory."InventoryLot"%ROWTYPE;
  v_deficit INT;
  v_take INT;
  v_avail INT;
  d RECORD;
BEGIN
  IF NEW."lotId" IS NULL OR NEW.type NOT IN ('USO','TRASH','VENDITA','CORRECTION_DOWN') THEN
    RETURN NEW;
  END IF;

  -- Scarto di pezzi in fase: non esce da nessun lotto, quindi non si copre (S-528).
  IF NEW.type = 'TRASH' AND NEW."assemblyStageId" IS NOT NULL
     AND NEW."skuId" IS NULL AND NEW."itemId" IS NULL AND NEW."productPartId" IS NULL THEN
    RETURN NEW;
  END IF;

  v_deficit := -inventory.lot_stockable_quantity(NEW."lotId");
  IF v_deficit > 0 THEN
    SELECT * INTO v_lot FROM inventory."InventoryLot" WHERE id = NEW."lotId";

    FOR d IN
      SELECT o.id
        FROM inventory."InventoryLot" o
       WHERE o.id <> v_lot.id
         AND o.status = 'OPEN'
         AND CASE
               WHEN v_lot."productPartId" IS NOT NULL THEN o."productPartId" = v_lot."productPartId"
               WHEN v_lot."productId" IS NOT NULL THEN o."productId" = v_lot."productId" AND o."productPartId" IS NULL
               WHEN v_lot."itemId" IS NOT NULL THEN o."itemId" = v_lot."itemId"
               ELSE FALSE
             END
       ORDER BY
         CASE WHEN NEW.type = 'VENDITA' AND v_lot."productPartId" IS NULL AND v_lot."productId" IS NOT NULL
              THEN COALESCE(o."receivedAt", o."manufacturedAt", o."createdAt") END DESC,
         CASE WHEN NEW.type = 'VENDITA' AND v_lot."productPartId" IS NULL AND v_lot."productId" IS NOT NULL
              THEN o."createdAt" END DESC,
         COALESCE(o."receivedAt", o."manufacturedAt", o."createdAt"), o."createdAt"
       FOR UPDATE
    LOOP
      EXIT WHEN v_deficit <= 0;
      v_avail := inventory.lot_stockable_quantity(d.id);
      CONTINUE WHEN v_avail <= 0;
      v_take := LEAST(v_avail, v_deficit);
      INSERT INTO inventory."InventoryLotAdjustment" ("lotId", quantity, reason, "movementId", "batchId", note, "byUserId")
      VALUES
        (d.id, -v_take, 'AUTO_COVER', NEW.id, NEW.id,
         format('Pezzi spostati sul lotto %s: l''uscita %s ne superava il residuo', v_lot.code, NEW.type), NEW."byUserId"),
        (v_lot.id, v_take, 'AUTO_COVER', NEW.id, NEW.id,
         format('Copertura automatica di un''uscita %s oltre il residuo del lotto', NEW.type), NEW."byUserId");
      v_deficit := v_deficit - v_take;
    END LOOP;
  END IF;

  -- Lo stato del lotto tiene conto delle rettifiche (il trigger storico no).
  PERFORM inventory.refresh_lot_status(NEW."lotId");
  RETURN NEW;
END;
$$;

DO $$
DECLARE
  v_batch UUID := gen_random_uuid();
  v_realigned_at TIMESTAMPTZ;
BEGIN
  SELECT MIN(a."createdAt") INTO v_realigned_at
    FROM inventory."InventoryLotAdjustment" a WHERE a.reason = 'REALIGN';

  CREATE TEMP TABLE stage_scrap ON COMMIT DROP AS
  SELECT m.id, m."lotId" AS old_lot, m.quantity, m.date,
         (SELECT s."lotId" FROM inventory."Movement" s
           WHERE s.type = 'STAGE_IN' AND s."lotId" IS NOT NULL
             AND s."assemblyOrderId" = m."assemblyOrderId"
             AND s."assemblyStageId" = m."assemblyStageId"
             AND s.date <= m.date
           ORDER BY s.date DESC LIMIT 1) AS wip_lot
    FROM inventory."Movement" m
   WHERE m.type = 'TRASH' AND m."assemblyStageId" IS NOT NULL AND m."lotId" IS NOT NULL
     AND m."skuId" IS NULL AND m."itemId" IS NULL AND m."productPartId" IS NULL;

  UPDATE inventory."Movement" m SET "lotId" = x.wip_lot
    FROM stage_scrap x
   WHERE m.id = x.id AND x.wip_lot IS NOT NULL AND x.wip_lot <> x.old_lot;

  INSERT INTO inventory."InventoryLotAdjustment" ("lotId", quantity, reason, "movementId", "batchId", note)
  SELECT x.old_lot, -x.quantity, 'REALIGN', x.id, v_batch,
         format('S-528, 30/12/2026: lo scarto di %s pezzi in fase del %s non conta più nel lotto; era già nel riallineamento del 16/11. Residuo invariato.',
                x.quantity, to_char(x.date AT TIME ZONE 'Europe/Rome', 'DD/MM/YYYY'))
    FROM stage_scrap x
   WHERE x.date < v_realigned_at AND x.quantity > 0;

  PERFORM inventory.refresh_lot_status(t.old_lot)
     FROM (SELECT DISTINCT old_lot FROM stage_scrap) t;
END;
$$;
