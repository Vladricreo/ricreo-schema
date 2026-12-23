-- Kiosk per corridoi (23/12): quali corridoi mostra e per quali parla ogni TV.
-- Liste vuote = tutta la farm, come prima. Additiva.
ALTER TABLE "print-farm"."KioskDevice"
  ADD COLUMN "aisleCodes" TEXT[] DEFAULT ARRAY[]::TEXT[],
  ADD COLUMN "speakAisleCodes" TEXT[] DEFAULT ARRAY[]::TEXT[];
