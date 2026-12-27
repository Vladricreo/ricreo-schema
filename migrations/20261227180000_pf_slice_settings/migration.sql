-- Slicing dei piatti di un progetto Bambu (R-528): impostazioni ricordate sul progetto e, sul job,
-- materiale e ugello di ogni filamento. Solo aggiunte: i job e i progetti di prima restano validi.

ALTER TABLE "print-farm"."SourceProject" ADD COLUMN IF NOT EXISTS "sliceSettings" JSONB;
ALTER TABLE "print-farm"."SliceJob" ADD COLUMN IF NOT EXISTS "sliceInput" JSONB;

-- Il processo può essere quello del progetto, senza un profilo della farm.
ALTER TABLE "print-farm"."SliceJob" ALTER COLUMN "processProfileId" DROP NOT NULL;
