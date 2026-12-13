-- Progetto collegato, pezzo 2 (design 2026-12-12, R-453):
-- invio dei progetti dall'Organizzatore (token con ambito, impronte e file Progetto_).

-- ─── 1) ENUM: ambito del token ──────────────────────────────────────────────
DO $$
BEGIN
  CREATE TYPE "print-farm"."SlicerDeviceScope" AS ENUM ('SLICER_UPLOAD', 'PROJECT_SYNC');
EXCEPTION WHEN duplicate_object THEN null;
END $$;

-- ─── 2) SlicerDevice: ambito ────────────────────────────────────────────────
ALTER TABLE "print-farm"."SlicerDevice" ADD COLUMN IF NOT EXISTS "scope" "print-farm"."SlicerDeviceScope" NOT NULL DEFAULT 'SLICER_UPLOAD';

-- ─── 3) SourceProject: cartella, impronta e file Progetto_ ──────────────────
ALTER TABLE "print-farm"."SourceProject" ADD COLUMN IF NOT EXISTS "organizerFolder" TEXT;
ALTER TABLE "print-farm"."SourceProject" ADD COLUMN IF NOT EXISTS "fileSha256" TEXT;
ALTER TABLE "print-farm"."SourceProject" ADD COLUMN IF NOT EXISTS "progettoBucketPath" TEXT;
ALTER TABLE "print-farm"."SourceProject" ADD COLUMN IF NOT EXISTS "progettoFingerprint" TEXT;
ALTER TABLE "print-farm"."SourceProject" ADD COLUMN IF NOT EXISTS "progettoReceivedAt" TIMESTAMPTZ(6);

CREATE INDEX IF NOT EXISTS "SourceProject_productId_organizerFolder_idx" ON "print-farm"."SourceProject" ("productId", "organizerFolder");

-- ─── 4) Un solo progetto ACTIVE per prodotto e cartella (riserva del lock della rotta) ───
-- Indice parziale: Prisma non lo esprime nello schema (commento sul modello SourceProject).
CREATE UNIQUE INDEX IF NOT EXISTS "SourceProject_active_organizer_folder_key" ON "print-farm"."SourceProject"("productId","organizerFolder") WHERE status = 'ACTIVE' AND "organizerFolder" IS NOT NULL;
