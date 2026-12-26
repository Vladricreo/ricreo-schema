-- Bozze Nuovi listing: un esito per store, non più uno per canale.
-- Amazon si pubblica su più paesi dalla stessa bozza ("storeKey" = marketplaceId): con la chiave
-- (bozza, canale) ogni paese sovrascriveva l'esito del precedente.
-- Prima la chiave nuova, poi si toglie la vecchia: le righe attuali la rispettano già (era più stretta).
-- La legge solo Product Console. Applicare subito prima del suo deploy: il codice vecchio registra
-- l'esito con la chiave vecchia.

-- CreateIndex
CREATE UNIQUE INDEX IF NOT EXISTS "CrossplatformListingDraftPublication_draft_store" ON "product"."CrossplatformListingDraftPublication"("draftId", "channel", "storeKey");

-- DropIndex
DROP INDEX IF EXISTS "product"."CrossplatformListingDraftPublication_draft_channel";
