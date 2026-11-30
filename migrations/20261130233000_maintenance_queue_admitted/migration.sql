-- Coda delle manutenzioni programmate (R-336, 30/11/2026).
--
-- [utente 30/11: «quando scattano le stampanti si mettono in manutenzione però
-- dovremmo farne poche alla volta, un valore definito in impostazioni, per ora
-- 6»; «si conta finché non sono state fatte»]. Istante in cui il giro di un
-- piano del modello ha preso un posto: da lì la stampante non riceve stampe
-- nuove; il posto si libera quando il giro è chiuso.
--
-- Solo aggiunte, ripetibile. Da applicare prima del deploy del codice che la legge.

ALTER TABLE "print-farm"."PrinterMaintenanceLog"
  ADD COLUMN IF NOT EXISTS "queueAdmittedAt" TIMESTAMPTZ(6);

CREATE INDEX IF NOT EXISTS "PrinterMaintenanceLog_queueAdmittedAt_idx"
  ON "print-farm"."PrinterMaintenanceLog"("queueAdmittedAt")
  WHERE "queueAdmittedAt" IS NOT NULL;

COMMENT ON COLUMN "print-farm"."PrinterMaintenanceLog"."queueAdmittedAt"
  IS 'Coda manutenzioni (R-336): quando il giro ha preso un posto. NULL = in coda o fuori coda.';
