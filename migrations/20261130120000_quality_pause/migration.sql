-- Pausa del controllo qualità a campione (R-319, 30/11/2026).
--
-- Sospende blocco, controlli nuovi e chiamate senza spegnere: alla ripresa vale ancora
-- `enabledSince` e i controlli aperti restano. In pausa ⇔ "pausedAt" non nullo e
-- ("pausedUntil" nullo o futuro). "pausedUntil" nullo = finché non la si riprende.
--
-- Solo aggiunte, ripetibile. Da applicare prima del deploy del codice che le legge.

ALTER TABLE "inventory"."QualityControlSettings"
  ADD COLUMN IF NOT EXISTS "pausedAt" TIMESTAMPTZ(6),
  ADD COLUMN IF NOT EXISTS "pausedUntil" TIMESTAMPTZ(6),
  ADD COLUMN IF NOT EXISTS "pausedByUserId" INTEGER;
