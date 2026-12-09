-- Consigli AI della dashboard admin di Inventory (09/12): un giro per riga con i dati inviati
-- a OpenAI, la risposta, i token e il costo stimato. Al massimo un giro RUNNING per tipo
-- (indice unico parziale): due clic insieme non pagano due chiamate.
-- Solo una tabella nuova: nessun effetto sulle altre app.

-- CreateTable
CREATE TABLE "inventory"."AiAdviceRun" (
    "id" UUID NOT NULL,
    "kind" TEXT NOT NULL DEFAULT 'dashboard',
    "status" TEXT NOT NULL,
    "startedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "startedById" INTEGER,
    "startedByName" TEXT,
    "completedAt" TIMESTAMPTZ(6),
    "error" TEXT,
    "result" JSONB,
    "dataSent" JSONB,
    "fingerprint" TEXT,
    "model" TEXT NOT NULL,
    "reasoning" TEXT NOT NULL,
    "usage" JSONB,
    "costUsd" DECIMAL(10,4),
    "durationMs" INTEGER,

    CONSTRAINT "AiAdviceRun_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "AiAdviceRun_status_check" CHECK ("status" IN ('RUNNING', 'COMPLETED', 'ERROR'))
);

-- CreateIndex
CREATE INDEX "AiAdviceRun_kind_startedAt_idx" ON "inventory"."AiAdviceRun"("kind", "startedAt" DESC);

-- Un solo giro in corso per tipo.
CREATE UNIQUE INDEX "AiAdviceRun_one_running" ON "inventory"."AiAdviceRun"("kind") WHERE "status" = 'RUNNING';

-- RLS: le app si collegano come proprietario (BYPASSRLS); anon e authenticated non vedono nulla.
ALTER TABLE "inventory"."AiAdviceRun" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "inventory"."AiAdviceRun" FROM anon, authenticated;
