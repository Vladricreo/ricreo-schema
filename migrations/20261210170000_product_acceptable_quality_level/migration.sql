-- R-431 (10/12/2026): qualità estetica accettabile del prodotto.
--
-- Product.acceptableQualityLevel: 1 Base, 2 Discreto, 3 Buono, 4 Perfetto.
-- Solo indicazione per chi assembla; non cambia i controlli qualità.
--
-- Additiva: colonna con default 4 (Perfetto), nessun dato riscritto.

ALTER TABLE "inventory"."Product"
  ADD COLUMN IF NOT EXISTS "acceptableQualityLevel" SMALLINT NOT NULL DEFAULT 4;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'Product_acceptableQualityLevel_check'
  ) THEN
    ALTER TABLE "inventory"."Product"
      ADD CONSTRAINT "Product_acceptableQualityLevel_check"
      CHECK ("acceptableQualityLevel" BETWEEN 1 AND 4);
  END IF;
END $$;
