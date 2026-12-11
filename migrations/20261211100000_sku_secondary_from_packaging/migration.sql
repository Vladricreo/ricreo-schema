-- ============================================================================
-- R-437 (11/12/2026, S-455): via il toggle «Nessun packaging secondario».
-- Il secondario dello SKU lo decide il packaging del prodotto:
--
--   Sku.requiresSecondaryPackage = esiste una riga ProductToPackage di classe
--     SECONDARY del prodotto assegnata a questo SKU o a tutti gli SKU (skuId NULL)
--   Sku.finalStageType          = SECOND_STAGE se ha il secondario, altrimenti FIRST_STAGE
--
-- Le colonne restano (assemblaggio, odette, rimborsi packaging, movimenti le
-- leggono) ma diventano copie calcolate dal DB: una guardia BEFORE INSERT/UPDATE
-- sullo SKU rimette sempre il valore calcolato, e i trigger su packaging del
-- prodotto, ItemSpec e PackagingType ricalcolano gli SKU toccati.
--
-- Prima dei trigger, i dati: le righe SECONDARY «per tutti gli SKU» valgono oggi
-- solo per gli SKU col toggle acceso. Per non cambiare cosa si consuma:
--   - prodotto con tutti gli SKU col toggle acceso → riga lasciata com'è;
--   - prodotto misto → riga copiata sugli SKU col toggle acceso, poi tolta;
--   - prodotto senza SKU col toggle acceso → riga tolta (non si consumava mai).
-- Le righe tolte sono salvate in inventory."_bak_20261211_secondary_generic".
-- Gli SKU incoerenti (toggle e assegnazione in disaccordo) prendono il valore
-- dell'assegnazione [utente 11/12].
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Conversione delle righe SECONDARY generiche (con i valori del toggle di oggi)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS "inventory"."_bak_20261211_secondary_generic" AS
SELECT p.*
FROM "inventory"."ProductToPackage" p
JOIN "inventory"."ItemSpec" s ON s.id = p."itemSpecId"
JOIN "inventory"."PackagingType" t ON t.id = s."packagingTypeId"
WHERE t.class = 'SECONDARY'
  AND p."skuId" IS NULL
  AND EXISTS (
    SELECT 1 FROM "inventory"."Sku" k
    WHERE k."productId" = p."productId" AND NOT k."requiresSecondaryPackage"
  );

ALTER TABLE "inventory"."_bak_20261211_secondary_generic" ENABLE ROW LEVEL SECURITY;

INSERT INTO "inventory"."ProductToPackage"
  (id, "productId", "itemSpecId", "skuId", "assemblyStageId", quantity, priority)
SELECT gen_random_uuid(), b."productId", b."itemSpecId", k.id, b."assemblyStageId", b.quantity, b.priority
FROM "inventory"."_bak_20261211_secondary_generic" b
JOIN "inventory"."Sku" k ON k."productId" = b."productId" AND k."requiresSecondaryPackage";

DELETE FROM "inventory"."ProductToPackage" p
USING "inventory"."_bak_20261211_secondary_generic" b
WHERE p.id = b.id;

-- ----------------------------------------------------------------------------
-- 2. Calcolo
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION "inventory"._inv_sku_has_secondary(p_product_id uuid, p_sku_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM "inventory"."ProductToPackage" p
    JOIN "inventory"."ItemSpec" s ON s.id = p."itemSpecId"
    JOIN "inventory"."PackagingType" t ON t.id = s."packagingTypeId"
    WHERE p."productId" = p_product_id
      AND (p."skuId" IS NULL OR p."skuId" = p_sku_id)
      AND t.class = 'SECONDARY'
  );
$$;

-- Guardia: chiunque scriva lo SKU, i due campi tornano quelli calcolati.
CREATE OR REPLACE FUNCTION "inventory"._inv_sku_secondary_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  NEW."requiresSecondaryPackage" := "inventory"._inv_sku_has_secondary(NEW."productId", NEW.id);
  NEW."finalStageType" := CASE
    WHEN NEW."requiresSecondaryPackage" THEN 'SECOND_STAGE'::"inventory"."AssemblyStageType"
    ELSE 'FIRST_STAGE'::"inventory"."AssemblyStageType"
  END;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS sku_secondary_guard ON "inventory"."Sku";
CREATE TRIGGER sku_secondary_guard
BEFORE INSERT OR UPDATE ON "inventory"."Sku"
FOR EACH ROW EXECUTE FUNCTION "inventory"._inv_sku_secondary_guard();

-- Ricalcolo degli SKU di un prodotto (p_sku_id NULL = tutti). La guardia
-- calcola i valori; qui si toccano solo gli SKU il cui valore cambia.
CREATE OR REPLACE FUNCTION "inventory"._inv_sku_secondary_refresh(p_product_id uuid, p_sku_id uuid)
RETURNS void
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF p_product_id IS NULL THEN
    RETURN;
  END IF;
  -- Prodotto in cancellazione: gli SKU spariscono con lui.
  IF NOT EXISTS (SELECT 1 FROM "inventory"."Product" WHERE id = p_product_id) THEN
    RETURN;
  END IF;
  UPDATE "inventory"."Sku" k
  SET "requiresSecondaryPackage" = NOT k."requiresSecondaryPackage"
  WHERE k."productId" = p_product_id
    AND (p_sku_id IS NULL OR k.id = p_sku_id)
    AND k."requiresSecondaryPackage" IS DISTINCT FROM "inventory"._inv_sku_has_secondary(k."productId", k.id);
END;
$$;

CREATE OR REPLACE FUNCTION "inventory"._inv_product_package_secondary_trigger()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM "inventory"._inv_sku_secondary_refresh(OLD."productId", OLD."skuId");
  END IF;
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    PERFORM "inventory"._inv_sku_secondary_refresh(NEW."productId", NEW."skuId");
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS product_package_secondary_refresh ON "inventory"."ProductToPackage";
CREATE TRIGGER product_package_secondary_refresh
AFTER INSERT OR UPDATE OR DELETE ON "inventory"."ProductToPackage"
FOR EACH ROW EXECUTE FUNCTION "inventory"._inv_product_package_secondary_trigger();

-- Cambio del tipo di packaging di una Spec: ricalcola i prodotti che la usano.
CREATE OR REPLACE FUNCTION "inventory"._inv_item_spec_secondary_trigger()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT DISTINCT "productId" FROM "inventory"."ProductToPackage" WHERE "itemSpecId" = NEW.id
  LOOP
    PERFORM "inventory"._inv_sku_secondary_refresh(r."productId", NULL);
  END LOOP;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS item_spec_secondary_refresh ON "inventory"."ItemSpec";
CREATE TRIGGER item_spec_secondary_refresh
AFTER UPDATE OF "packagingTypeId" ON "inventory"."ItemSpec"
FOR EACH ROW
WHEN (OLD."packagingTypeId" IS DISTINCT FROM NEW."packagingTypeId")
EXECUTE FUNCTION "inventory"._inv_item_spec_secondary_trigger();

-- Cambio di classe di un tipo di packaging: ricalcola i prodotti che lo usano.
CREATE OR REPLACE FUNCTION "inventory"._inv_packaging_type_secondary_trigger()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT DISTINCT p."productId"
    FROM "inventory"."ProductToPackage" p
    JOIN "inventory"."ItemSpec" s ON s.id = p."itemSpecId"
    WHERE s."packagingTypeId" = NEW.id
  LOOP
    PERFORM "inventory"._inv_sku_secondary_refresh(r."productId", NULL);
  END LOOP;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS packaging_type_secondary_refresh ON "inventory"."PackagingType";
CREATE TRIGGER packaging_type_secondary_refresh
AFTER UPDATE OF class ON "inventory"."PackagingType"
FOR EACH ROW
WHEN (OLD.class IS DISTINCT FROM NEW.class)
EXECUTE FUNCTION "inventory"._inv_packaging_type_secondary_trigger();

-- ----------------------------------------------------------------------------
-- 3. Riallineamento di tutti gli SKU (la guardia calcola i valori)
-- ----------------------------------------------------------------------------
UPDATE "inventory"."Sku" k
SET "requiresSecondaryPackage" = k."requiresSecondaryPackage"
WHERE k."requiresSecondaryPackage" IS DISTINCT FROM "inventory"._inv_sku_has_secondary(k."productId", k.id)
   OR k."finalStageType" IS DISTINCT FROM (CASE
        WHEN "inventory"._inv_sku_has_secondary(k."productId", k.id) THEN 'SECOND_STAGE'
        ELSE 'FIRST_STAGE' END)::"inventory"."AssemblyStageType";
