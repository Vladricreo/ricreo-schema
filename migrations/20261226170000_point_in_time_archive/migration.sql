-- Archivio dei Point in time (Miglioramento, 26/12/2026): un punto archiviato esce dalla lista
-- ma resta leggibile dai link e si può ripristinare.
-- Solo un'aggiunta: una colonna vuota in "product". I punti esistenti restano tutti in lista.
-- La legge e la scrive solo Product Console.

-- AlterTable
ALTER TABLE "product"."PointInTime" ADD COLUMN IF NOT EXISTS "archivedAt" TIMESTAMPTZ(6);
