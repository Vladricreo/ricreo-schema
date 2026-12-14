-- Combinati del kit (4a, R-452): dati del kit della ricetta combinata (LayoutKit).
ALTER TABLE "print-farm"."PlateLayout" ADD COLUMN IF NOT EXISTS "kit" JSONB;
