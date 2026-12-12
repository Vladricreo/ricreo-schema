-- R-442 (12/12/2026): SKU dismessi. isActive = false vuol dire «non si vende più»;
-- chi e quando lo ha dismesso. Le righe di oggi sono tutte attive e rispettano il CHECK.
ALTER TABLE inventory."Sku"
  ADD COLUMN "dismissedAt" timestamptz(6),
  ADD COLUMN "dismissedById" integer;

ALTER TABLE inventory."Sku"
  ADD CONSTRAINT "Sku_dismissedById_fkey"
  FOREIGN KEY ("dismissedById") REFERENCES public."User"(id)
  ON DELETE SET NULL ON UPDATE CASCADE;

ALTER TABLE inventory."Sku"
  ADD CONSTRAINT sku_dismissed_consistent
  CHECK ("isActive" = ("dismissedAt" IS NULL));
