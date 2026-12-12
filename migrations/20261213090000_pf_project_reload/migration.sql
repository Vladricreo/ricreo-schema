-- Progetto collegato, pezzo 1 (design 2026-12-12, R-448, R-454):
-- ricarica di una versione nuova del progetto e storico delle ricette.

-- ─── 1) ENUM: ricetta in attesa di una decisione ────────────────────────────
ALTER TYPE "print-farm"."PlateLayoutStatus" ADD VALUE IF NOT EXISTS 'NEEDS_REVIEW';

-- ─── 2) SourceProject: anteprima e cose da rivedere ─────────────────────────
ALTER TABLE "print-farm"."SourceProject" ADD COLUMN IF NOT EXISTS "previewPath" TEXT;
ALTER TABLE "print-farm"."SourceProject" ADD COLUMN IF NOT EXISTS "reviewItems" JSONB;

-- ─── 3) PlateLayout: storico e gruppo di modelli compatibili ────────────────
ALTER TABLE "print-farm"."PlateLayout" ADD COLUMN IF NOT EXISTS "previousLayoutId" UUID;
ALTER TABLE "print-farm"."PlateLayout" ADD COLUMN IF NOT EXISTS "compatibleModelIds" INTEGER[] NOT NULL DEFAULT ARRAY[]::INTEGER[];

CREATE UNIQUE INDEX IF NOT EXISTS "PlateLayout_previousLayoutId_key" ON "print-farm"."PlateLayout" ("previousLayoutId");

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'PlateLayout_previousLayoutId_fkey') THEN
    ALTER TABLE "print-farm"."PlateLayout"
      ADD CONSTRAINT "PlateLayout_previousLayoutId_fkey"
      FOREIGN KEY ("previousLayoutId") REFERENCES "print-farm"."PlateLayout" ("id")
      ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;
END $$;
