-- Costruttore automatico dei piatti (design 2026-12-12, R-443):
-- ricetta del piatto (PlateLayout) e collegamento degli SliceJob.
-- Idempotente: CREATE ... IF NOT EXISTS / DO $$ ... pg_constraint.

-- ─── 1) ENUM ────────────────────────────────────────────────────────────────
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE n.nspname = 'print-farm' AND t.typname = 'PlateLayoutStatus'
  ) THEN
    CREATE TYPE "print-farm"."PlateLayoutStatus" AS ENUM (
      'PROPOSED', 'NEEDS_SUPPORTS', 'SLICING', 'READY', 'FAILED', 'DISCARDED'
    );
  END IF;
END $$;

-- ─── 2) Tabella: PlateLayout ────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "print-farm"."PlateLayout" (
  "id"              UUID                              NOT NULL DEFAULT gen_random_uuid(),
  "sourceProjectId" UUID                              NOT NULL,
  "printerModelId"  INTEGER                           NOT NULL,
  "name"            TEXT                              NOT NULL,
  "parts"           JSONB                             NOT NULL,
  "placements"      JSONB                             NOT NULL,
  "params"          JSONB                             NOT NULL,
  "objectCount"     INTEGER                           NOT NULL DEFAULT 0,
  "isCombined"      BOOLEAN                           NOT NULL DEFAULT false,
  "status"          "print-farm"."PlateLayoutStatus"  NOT NULL DEFAULT 'PROPOSED',
  "season"          TEXT,
  "bucketPath"      TEXT,
  "errorMessage"    TEXT,
  "notes"           TEXT,
  "createdAt"       TIMESTAMPTZ(6)                    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt"       TIMESTAMPTZ(6)                    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "PlateLayout_pkey" PRIMARY KEY ("id")
);

CREATE INDEX IF NOT EXISTS "PlateLayout_sourceProjectId_idx" ON "print-farm"."PlateLayout" ("sourceProjectId");
CREATE INDEX IF NOT EXISTS "PlateLayout_printerModelId_idx" ON "print-farm"."PlateLayout" ("printerModelId");
CREATE INDEX IF NOT EXISTS "PlateLayout_status_idx" ON "print-farm"."PlateLayout" ("status");

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'PlateLayout_sourceProjectId_fkey') THEN
    ALTER TABLE "print-farm"."PlateLayout"
      ADD CONSTRAINT "PlateLayout_sourceProjectId_fkey"
      FOREIGN KEY ("sourceProjectId") REFERENCES "print-farm"."SourceProject" ("id")
      ON DELETE CASCADE ON UPDATE CASCADE;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'PlateLayout_printerModelId_fkey') THEN
    ALTER TABLE "print-farm"."PlateLayout"
      ADD CONSTRAINT "PlateLayout_printerModelId_fkey"
      FOREIGN KEY ("printerModelId") REFERENCES "print-farm"."PrinterModel" ("id")
      ON DELETE RESTRICT ON UPDATE CASCADE;
  END IF;
END $$;

-- ─── 3) SliceJob: piatto del costruttore, piatto sorgente facoltativo ───────
ALTER TABLE "print-farm"."SliceJob" ADD COLUMN IF NOT EXISTS "plateLayoutId" UUID;
ALTER TABLE "print-farm"."SliceJob" ALTER COLUMN "sourcePlateId" DROP NOT NULL;

CREATE INDEX IF NOT EXISTS "SliceJob_plateLayoutId_idx" ON "print-farm"."SliceJob" ("plateLayoutId");

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'SliceJob_plateLayoutId_fkey') THEN
    ALTER TABLE "print-farm"."SliceJob"
      ADD CONSTRAINT "SliceJob_plateLayoutId_fkey"
      FOREIGN KEY ("plateLayoutId") REFERENCES "print-farm"."PlateLayout" ("id")
      ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;
END $$;
