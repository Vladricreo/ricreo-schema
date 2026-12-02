-- Piani di manutenzione per modello di stampante (R-335, 30/11/2026).
--
-- [utente 30/11: «basterebbe fare dei piani per modello stampante»]. Una sola
-- definizione (cadenza, soglie, tempo previsto, checklist con voci solo con o
-- senza AMS, ricambi) per tutte le stampanti del modello; ogni stampante tiene
-- il suo PrinterMaintenancePlan collegato con scadenza e conteggio.
--
-- Solo aggiunte, ripetibile. Da applicare prima del deploy del codice che le legge.

CREATE TABLE IF NOT EXISTS "print-farm"."PrinterModelMaintenancePlan" (
  "id" UUID NOT NULL,
  "number" BIGSERIAL NOT NULL,
  "printerModelId" INTEGER NOT NULL,
  "programKey" TEXT,
  "type" "print-farm"."MaintenanceType" NOT NULL DEFAULT 'ORDINARY',
  "title" TEXT NOT NULL,
  "description" TEXT,
  "checklistTemplate" JSONB,
  "suggestedParts" JSONB,
  "estimatedDurationMin" INTEGER,
  "recurrenceMode" "print-farm"."MaintenanceRecurrenceMode" NOT NULL DEFAULT 'MONTHLY',
  "intervalValue" INTEGER,
  "graceDays" INTEGER DEFAULT 7,
  "remindBeforeDays" INTEGER NOT NULL DEFAULT 3,
  "usagePrintHours" INTEGER,
  "usageMaterialRules" JSONB,
  "active" BOOLEAN NOT NULL DEFAULT true,
  "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "createdBy" TEXT,
  "updatedBy" TEXT,
  CONSTRAINT "PrinterModelMaintenancePlan_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX IF NOT EXISTS "PrinterModelMaintenancePlan_number_key"
  ON "print-farm"."PrinterModelMaintenancePlan"("number");
CREATE UNIQUE INDEX IF NOT EXISTS "PrinterModelMaintenancePlan_printerModelId_programKey_key"
  ON "print-farm"."PrinterModelMaintenancePlan"("printerModelId", "programKey");
CREATE INDEX IF NOT EXISTS "PrinterModelMaintenancePlan_active_idx"
  ON "print-farm"."PrinterModelMaintenancePlan"("active");

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'PrinterModelMaintenancePlan_printerModelId_fkey'
  ) THEN
    ALTER TABLE "print-farm"."PrinterModelMaintenancePlan"
      ADD CONSTRAINT "PrinterModelMaintenancePlan_printerModelId_fkey"
      FOREIGN KEY ("printerModelId") REFERENCES "print-farm"."PrinterModel"("id")
      ON DELETE RESTRICT ON UPDATE CASCADE;
  END IF;
END $$;

ALTER TABLE "print-farm"."PrinterMaintenancePlan"
  ADD COLUMN IF NOT EXISTS "modelPlanId" UUID;

CREATE INDEX IF NOT EXISTS "PrinterMaintenancePlan_modelPlanId_idx"
  ON "print-farm"."PrinterMaintenancePlan"("modelPlanId");

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'PrinterMaintenancePlan_modelPlanId_fkey'
  ) THEN
    ALTER TABLE "print-farm"."PrinterMaintenancePlan"
      ADD CONSTRAINT "PrinterMaintenancePlan_modelPlanId_fkey"
      FOREIGN KEY ("modelPlanId") REFERENCES "print-farm"."PrinterModelMaintenancePlan"("id")
      ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;
END $$;

COMMENT ON TABLE "print-farm"."PrinterModelMaintenancePlan"
  IS 'Piano di manutenzione di un modello di stampante (R-335): checklist con voci condizionate da AMS, ricambi, cadenza, soglie, tempo previsto.';
COMMENT ON COLUMN "print-farm"."PrinterMaintenancePlan"."modelPlanId"
  IS 'Piano del modello da cui viene (R-335). NULL = piano creato a mano per la stampante.';
