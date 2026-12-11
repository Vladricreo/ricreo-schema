-- ============================================================================
-- R-437 fase 2 (A-766, 11/12/2026): via la colonna Sku.requiresSecondaryPackage.
--
-- «Ha il secondario» = Sku.finalStageType è SECOND_STAGE, calcolato dal DB dal
-- packaging assegnato allo SKU (migrazione 20261211100000). Nessuna app legge più
-- la colonna: Inventory 756584fd, Print Farm (schema ba59bfa), Product Console
-- 47be396. Va applicata solo dopo il deploy di queste versioni: i client Prisma
-- vecchi selezionano tutte le colonne dello SKU.
--
-- Guardia e ricalcolo ora scrivono solo finalStageType.
-- ============================================================================

CREATE OR REPLACE FUNCTION "inventory"._inv_sku_secondary_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  NEW."finalStageType" := CASE
    WHEN "inventory"._inv_sku_has_secondary(NEW."productId", NEW.id)
      THEN 'SECOND_STAGE'::"inventory"."AssemblyStageType"
    ELSE 'FIRST_STAGE'::"inventory"."AssemblyStageType"
  END;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION "inventory"._inv_sku_secondary_refresh(p_product_id uuid, p_sku_id uuid)
RETURNS void
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF p_product_id IS NULL THEN
    RETURN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM "inventory"."Product" WHERE id = p_product_id) THEN
    RETURN;
  END IF;
  -- La guardia ricalcola finalStageType: qui si toccano solo gli SKU che cambiano.
  UPDATE "inventory"."Sku" k
  SET "finalStageType" = k."finalStageType"
  WHERE k."productId" = p_product_id
    AND (p_sku_id IS NULL OR k.id = p_sku_id)
    AND (k."finalStageType" = 'SECOND_STAGE') IS DISTINCT FROM "inventory"._inv_sku_has_secondary(k."productId", k.id);
END;
$$;

ALTER TABLE "inventory"."Sku" DROP COLUMN IF EXISTS "requiresSecondaryPackage";
