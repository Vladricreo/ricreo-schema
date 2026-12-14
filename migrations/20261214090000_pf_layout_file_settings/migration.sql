-- Progetto collegato, pezzo 3a: impostazioni dei file (ricette e slicing).

-- ─── 1) PlateLayout: impostazioni di processo lette dal file/Progetto_ ───────
ALTER TABLE "print-farm"."PlateLayout" ADD COLUMN IF NOT EXISTS "settings" JSONB;

-- ─── 2) SliceJob: preset derivato usato per lo slicing ──────────────────────
ALTER TABLE "print-farm"."SliceJob" ADD COLUMN IF NOT EXISTS "derivedPresetName" TEXT;
