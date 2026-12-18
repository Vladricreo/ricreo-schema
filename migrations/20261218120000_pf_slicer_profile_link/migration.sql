set lock_timeout = '5s';

-- =====================================================================
-- Collegamenti dei profili filamento Orca a categoria + brand (R-501)
-- =====================================================================
-- Un profilo FILAMENT si collega a categoria + brand (+ famiglia ItemSpec,
-- + modello stampante). Brand NULL = «categoria senza brand» (ripiego).
-- Tabella nuova e vuota: nessun lock su tabelle esistenti, nessun backfill.
-- =====================================================================

-- CreateTable
CREATE TABLE "print-farm"."SlicerProfileLink" (
    "id" UUID NOT NULL,
    "profileId" UUID NOT NULL,
    "categoryId" UUID NOT NULL,
    "brandId" UUID,
    "itemSpecId" UUID,
    "printerModelId" INTEGER,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "SlicerProfileLink_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "SlicerProfileLink_profileId_idx" ON "print-farm"."SlicerProfileLink"("profileId");

-- CreateIndex
CREATE INDEX "SlicerProfileLink_categoryId_brandId_idx" ON "print-farm"."SlicerProfileLink"("categoryId", "brandId");

-- Unicità del collegamento: NULL = NULL (due righe «PLA, senza brand, senza modello»
-- sono la stessa chiave). Prisma non esprime NULLS NOT DISTINCT: indice solo in SQL.
CREATE UNIQUE INDEX "SlicerProfileLink_key_nulls_not_distinct"
    ON "print-farm"."SlicerProfileLink"("categoryId", "brandId", "itemSpecId", "printerModelId") NULLS NOT DISTINCT;

-- AddForeignKey
ALTER TABLE "print-farm"."SlicerProfileLink" ADD CONSTRAINT "SlicerProfileLink_profileId_fkey" FOREIGN KEY ("profileId") REFERENCES "print-farm"."SlicerProfile"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "print-farm"."SlicerProfileLink" ADD CONSTRAINT "SlicerProfileLink_categoryId_fkey" FOREIGN KEY ("categoryId") REFERENCES "inventory"."Category"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "print-farm"."SlicerProfileLink" ADD CONSTRAINT "SlicerProfileLink_brandId_fkey" FOREIGN KEY ("brandId") REFERENCES "inventory"."Brand"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "print-farm"."SlicerProfileLink" ADD CONSTRAINT "SlicerProfileLink_itemSpecId_fkey" FOREIGN KEY ("itemSpecId") REFERENCES "inventory"."ItemSpec"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "print-farm"."SlicerProfileLink" ADD CONSTRAINT "SlicerProfileLink_printerModelId_fkey" FOREIGN KEY ("printerModelId") REFERENCES "print-farm"."PrinterModel"("id") ON DELETE CASCADE ON UPDATE CASCADE;
