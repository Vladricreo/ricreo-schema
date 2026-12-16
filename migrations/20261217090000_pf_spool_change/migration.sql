set lock_timeout = '5s';

-- =====================================================================
-- Registro dei cambi bobina per «Annulla swap» (Print Farm)
-- =====================================================================
-- Una riga per scrittura (smontaggio, montaggio, apertura di busta) con lo
-- stato toccato prima e dopo. Nessuna FK su bobine, carichi e movimenti:
-- l'annulla li può cancellare e la riga deve restare.
-- Tabella nuova e vuota: nessun lock su tabelle esistenti.
-- =====================================================================

-- CreateTable
CREATE TABLE "print-farm"."PrinterSpoolChange" (
    "id" UUID NOT NULL,
    "changeId" UUID NOT NULL,
    "printerId" UUID,
    "target" JSONB,
    "kind" TEXT NOT NULL,
    "reason" TEXT NOT NULL,
    "printActive" BOOLEAN NOT NULL,
    "userId" INTEGER NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "before" JSONB NOT NULL,
    "after" JSONB NOT NULL,
    "filamentLoadId" UUID,
    "movementId" UUID,
    "stockBefore" INTEGER,
    "hostUnmount" BOOLEAN NOT NULL DEFAULT false,
    "undoneAt" TIMESTAMPTZ(6),
    "undoneByUserId" INTEGER,

    CONSTRAINT "PrinterSpoolChange_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "PrinterSpoolChange_kind_check" CHECK ("kind" IN ('UNMOUNT', 'MOUNT', 'OPEN')),
    CONSTRAINT "PrinterSpoolChange_reason_check" CHECK ("reason" IN ('swap', 'runout', 'other'))
);

-- CreateIndex
CREATE INDEX "PrinterSpoolChange_printerId_createdAt_idx" ON "print-farm"."PrinterSpoolChange"("printerId", "createdAt");

-- CreateIndex
CREATE INDEX "PrinterSpoolChange_changeId_idx" ON "print-farm"."PrinterSpoolChange"("changeId");

COMMENT ON TABLE "print-farm"."PrinterSpoolChange" IS
  'Registro dei cambi bobina per «Annulla swap»: stato toccato prima e dopo ogni scrittura.';

-- RLS come le tabelle sorelle: l'app legge e scrive solo dal server con Prisma.
ALTER TABLE "print-farm"."PrinterSpoolChange" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "print-farm"."PrinterSpoolChange" FROM anon, authenticated;
