-- Faccia a terra in 3D: scelta della faccia per parte (R-467).
-- Mappa { [sourceObjectIndex]: FaceChoice }; null = scelta automatica della farm.
ALTER TABLE "print-farm"."SourceProject" ADD COLUMN IF NOT EXISTS "faceChoices" JSONB;
