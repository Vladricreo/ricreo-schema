-- Audit prestazioni 09/12/2026: indice doppio nello schema inventory.
-- Resta AssemblyStage_pkey, su cui puntano tutte le FK (tolto @unique da id).
-- Una sola istruzione per file: DROP INDEX CONCURRENTLY non blocca letture e scritture
-- e non può stare in una transazione. Idempotente (IF EXISTS).
DROP INDEX CONCURRENTLY IF EXISTS "inventory"."AssemblyStage_id_key";
