-- Audit prestazioni 09/12/2026: indice doppio nello schema inventory.
-- Resta Movement_date_idx (date DESC), dichiarato nello schema Prisma (questo era creato a mano da stock_views_and_triggers.sql).
-- Una sola istruzione per file: DROP INDEX CONCURRENTLY non blocca letture e scritture
-- e non può stare in una transazione. Idempotente (IF EXISTS).
DROP INDEX CONCURRENTLY IF EXISTS "inventory"."idx_movement_date";
