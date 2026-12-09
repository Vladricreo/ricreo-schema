-- Audit prestazioni 09/12/2026: indice doppio nello schema inventory.
-- Resta WarehouseShelfGroup_order_key, unique sulla stessa colonna (tolto @@index).
-- Una sola istruzione per file: DROP INDEX CONCURRENTLY non blocca letture e scritture
-- e non può stare in una transazione. Idempotente (IF EXISTS).
DROP INDEX CONCURRENTLY IF EXISTS "inventory"."WarehouseShelfGroup_order_idx";
