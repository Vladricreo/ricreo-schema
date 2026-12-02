-- Foto e causa degli scarti in assemblaggio (02/12/2026).
--
-- Due soglie nelle impostazioni qualità (0 = spento, default) e una richiesta in sospeso per
-- ordine: al massimo una OPEN per ordine (indice unico parziale). I movimenti TRASH che non
-- sono difetti (es. «Correggi etichette avanzate») si segnano a parte e non contano.
-- Spec: client/docs/superpowers/specs/2026-12-02-scarti-foto-causa-design.md
--
-- Solo aggiunte, ripetibile. Da applicare prima del deploy del codice che le legge.

ALTER TABLE "inventory"."QualityControlSettings"
  ADD COLUMN IF NOT EXISTS "scrapPhotoEvery" INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS "scrapCauseEvery" INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS "scrapPhotoSince" TIMESTAMPTZ(6),
  ADD COLUMN IF NOT EXISTS "scrapCauseSince" TIMESTAMPTZ(6);

DO $$
BEGIN
  CREATE TYPE "inventory"."QualityScrapPromptStatus" AS ENUM ('OPEN', 'ANSWERED', 'CLOSED');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

CREATE TABLE IF NOT EXISTS "inventory"."QualityScrapPrompt" (
  "id"                UUID                                  NOT NULL,
  "assemblyOrderId"   UUID                                  NOT NULL,
  "stageType"         "inventory"."AssemblyStageType",
  "triggeredByUserId" INTEGER,
  "needsPhoto"        BOOLEAN                               NOT NULL DEFAULT false,
  "needsCause"        BOOLEAN                               NOT NULL DEFAULT false,
  "photoAtCount"      INTEGER,
  "causeAtCount"      INTEGER,
  "scrapCountFrom"    INTEGER                               NOT NULL DEFAULT 0,
  "scrapCountAt"      INTEGER                               NOT NULL DEFAULT 0,
  "status"            "inventory"."QualityScrapPromptStatus" NOT NULL DEFAULT 'OPEN',
  "issueId"           UUID,
  "closeNote"         TEXT,
  "closedByUserId"    INTEGER,
  "postponedCount"    INTEGER                               NOT NULL DEFAULT 0,
  "lastPostponedAt"   TIMESTAMPTZ(6),
  "answeredAt"        TIMESTAMPTZ(6),
  "createdAt"         TIMESTAMPTZ(6)                        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt"         TIMESTAMPTZ(6)                        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "QualityScrapPrompt_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "QualityScrapPrompt_assemblyOrderId_fkey" FOREIGN KEY ("assemblyOrderId")
    REFERENCES "inventory"."AssemblyOrder"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "QualityScrapPrompt_issueId_fkey" FOREIGN KEY ("issueId")
    REFERENCES "inventory"."QualityIssue"("id") ON DELETE SET NULL ON UPDATE CASCADE
);
CREATE UNIQUE INDEX IF NOT EXISTS "QualityScrapPrompt_issueId_key"
  ON "inventory"."QualityScrapPrompt"("issueId");
CREATE INDEX IF NOT EXISTS "QualityScrapPrompt_assemblyOrderId_createdAt_idx"
  ON "inventory"."QualityScrapPrompt"("assemblyOrderId", "createdAt");
CREATE INDEX IF NOT EXISTS "QualityScrapPrompt_status_createdAt_idx"
  ON "inventory"."QualityScrapPrompt"("status", "createdAt");
-- Una sola richiesta aperta per ordine: due tablet che scartano insieme non la raddoppiano.
CREATE UNIQUE INDEX IF NOT EXISTS "QualityScrapPrompt_one_open_per_order"
  ON "inventory"."QualityScrapPrompt"("assemblyOrderId") WHERE "status" = 'OPEN';

CREATE TABLE IF NOT EXISTS "inventory"."QualityScrapIgnoredMovement" (
  "movementId" UUID           NOT NULL,
  "createdAt"  TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "QualityScrapIgnoredMovement_pkey" PRIMARY KEY ("movementId"),
  CONSTRAINT "QualityScrapIgnoredMovement_movementId_fkey" FOREIGN KEY ("movementId")
    REFERENCES "inventory"."Movement"("id") ON DELETE CASCADE ON UPDATE CASCADE
);

-- RLS: come le altre tabelle qualità, niente accesso da API; le app usano postgres/service_role.
DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['QualityScrapPrompt', 'QualityScrapIgnoredMovement'] LOOP
    EXECUTE format('ALTER TABLE "inventory".%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON "inventory".%I FROM anon, authenticated', t);
  END LOOP;
END $$;

COMMENT ON TABLE "inventory"."QualityScrapPrompt" IS
  'Richiesta di foto o causa dopo N/M scarti di un ordine di assemblaggio; al massimo una aperta per ordine.';
COMMENT ON TABLE "inventory"."QualityScrapIgnoredMovement" IS
  'Movimenti TRASH legati a un ordine che non sono difetti: non contano per foto e causa degli scarti.';
