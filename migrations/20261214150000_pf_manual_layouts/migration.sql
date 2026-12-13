-- Progetto collegato, pezzo 3b: disposizioni a mano dai Progetto_ (R-464, R-466).

-- ─── 1) ENUM: origine della ricetta ─────────────────────────────────────────
DO $$
BEGIN
  CREATE TYPE "print-farm"."PlateLayoutKind" AS ENUM ('COMPUTED', 'MANUAL');
EXCEPTION WHEN duplicate_object THEN null;
END $$;

-- ─── 2) PlateLayout: origine, scelta e dati della ricetta a mano ────────────
-- Le righe esistenti restano COMPUTED e chosen = true.
ALTER TABLE "print-farm"."PlateLayout" ADD COLUMN IF NOT EXISTS "kind" "print-farm"."PlateLayoutKind" NOT NULL DEFAULT 'COMPUTED';
ALTER TABLE "print-farm"."PlateLayout" ADD COLUMN IF NOT EXISTS "chosen" BOOLEAN NOT NULL DEFAULT true;
ALTER TABLE "print-farm"."PlateLayout" ADD COLUMN IF NOT EXISTS "chosenByUser" BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE "print-farm"."PlateLayout" ADD COLUMN IF NOT EXISTS "manual" JSONB;

-- ─── 3) Indice ──────────────────────────────────────────────────────────────
CREATE INDEX IF NOT EXISTS "PlateLayout_sourceProjectId_kind_idx" ON "print-farm"."PlateLayout"("sourceProjectId", "kind");

-- ─── 4) Ricette scartate: mai scelte (R-466) ────────────────────────────────
-- Le righe DISCARDED di prima hanno chosen = true dal default: con chosen = false «Genera»
-- sceglie la ricetta della farm nuova dello stesso slot.
UPDATE "print-farm"."PlateLayout" SET "chosen" = false WHERE "status" = 'DISCARDED' AND "chosen" = true;
