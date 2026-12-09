set lock_timeout = '5s';

-- =====================================================================
-- Consigli AI della Panoramica (Print Farm, solo admin)
-- =====================================================================
-- Un calcolo per riga: i numeri della farm inviati a OpenAI (dataSent) e i
-- consigli ricevuti (result). Le righe `done` sono lo storico; un errore non
-- cancella i risultati precedenti. `runningSlot` vale 1 solo mentre il calcolo
-- è in corso: l'indice unico ammette un solo calcolo alla volta.
-- Tabella nuova e vuota: nessun lock su tabelle esistenti.
-- =====================================================================

-- CreateTable
CREATE TABLE "print-farm"."FarmAiAdvice" (
    "id" UUID NOT NULL,
    "status" TEXT NOT NULL,
    "runningSlot" INTEGER,
    "fingerprint" TEXT NOT NULL,
    "result" JSONB,
    "dataSent" JSONB NOT NULL,
    "model" TEXT NOT NULL,
    "reasoningEffort" TEXT,
    "maxOutputTokens" INTEGER NOT NULL,
    "inputTokens" INTEGER,
    "cachedInputTokens" INTEGER,
    "outputTokens" INTEGER,
    "reasoningTokens" INTEGER,
    "costUsd" DECIMAL(10,4),
    "durationMs" INTEGER,
    "error" TEXT,
    "startedByUserId" INTEGER,
    "startedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "completedAt" TIMESTAMPTZ(6),

    CONSTRAINT "FarmAiAdvice_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "FarmAiAdvice_status_check" CHECK ("status" IN ('running', 'done', 'error'))
);

-- CreateIndex
CREATE UNIQUE INDEX "FarmAiAdvice_runningSlot_key" ON "print-farm"."FarmAiAdvice"("runningSlot");

-- CreateIndex
CREATE INDEX "FarmAiAdvice_status_completedAt_idx" ON "print-farm"."FarmAiAdvice"("status", "completedAt" DESC);

COMMENT ON TABLE "print-farm"."FarmAiAdvice" IS
  'Consigli AI della Panoramica: un calcolo per riga (numeri inviati, risposta, costo). Solo admin, lanciati a mano.';

-- RLS come le tabelle sorelle: l'app legge e scrive solo dal server con Prisma.
ALTER TABLE "print-farm"."FarmAiAdvice" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "print-farm"."FarmAiAdvice" FROM anon, authenticated;
