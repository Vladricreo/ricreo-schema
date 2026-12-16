-- R-486 (utente 16/12): scarti in tre voci, senza cambiare le colonne esistenti.
--
--  - "scrapEnd": non buoni di una stampa finita (scarto a fine stampa);
--  - "scrapMid": non buoni di una stampa fallita o annullata che ha consumato
--    filamento (scarto a metà stampa);
--  - "notScrap": fallita o annullata senza filamento (0%), o mai partita;
--  - "unknownScrap": fallita o annullata senza percentuale né grammi (dati
--    vecchi): non si sa, resta fuori da entrambi gli scarti.
--
-- Le quattro colonne sommate danno "notGood". `quantityFailed` e `partsRejected`
-- restano «non buoni» (scheduler, ordini, ristampe).
--
-- La leggono anche Finance (funzioni stampanti_*), Paperclip
-- (gemello.ops_check_stampa) e le pagine lotto di Inventory: questa migrazione va
-- applicata prima delle loro.

CREATE OR REPLACE VIEW "print-farm"."v_pf_scrap_pieces" AS
SELECT
  p."lineId",
  p."harvestId",
  p."assignmentId",
  p."printerId",
  p."printRunId",
  p."harvestedAt",
  p."productionJobId",
  p."productPartId",
  p."printOutcome",
  p."good",
  p."notGood",
  p."scrap" AS "scrapEnd",
  CASE
    WHEN p."printOutcome" IN ('FAILED', 'CANCELLED') AND f."consumed" THEN p."notGood"
    ELSE 0
  END AS "scrapMid",
  CASE
    WHEN p."printOutcome" = 'NOT_STARTED'
      OR (p."printOutcome" IN ('FAILED', 'CANCELLED') AND f."consumed" IS FALSE)
    THEN p."notGood"
    ELSE 0
  END AS "notScrap",
  CASE
    WHEN p."printOutcome" IN ('FAILED', 'CANCELLED') AND f."consumed" IS NULL THEN p."notGood"
    ELSE 0
  END AS "unknownScrap"
FROM "print-farm"."v_pf_harvest_pieces" p
LEFT JOIN "print-farm"."PrintRun" r ON r."id" = p."printRunId"
LEFT JOIN "print-farm"."PrintRunMetrics" m ON m."printRunId" = r."id"
-- TRUE = c'è traccia di filamento; FALSE = 0% e nessun grammo; NULL = nessun dato.
CROSS JOIN LATERAL (
  SELECT
    CASE
      WHEN m."filamentUsedGrams" > 0
        OR m."lastSnapshotGrams" > 0
        OR r."completionPercent" > 0
        OR EXISTS (
          SELECT 1
          FROM "print-farm"."PrintRunSpoolConsumption" c
          WHERE c."printRunId" = r."id" AND c."gramsUsed" > 0
        )
      THEN TRUE
      WHEN r."completionPercent" = 0 THEN FALSE
    END AS "consumed"
) f;

COMMENT ON VIEW "print-farm"."v_pf_scrap_pieces" IS
  'Pezzi non buoni di ogni scarico divisi in scrapEnd (stampa finita), scrapMid (fallita o annullata con filamento consumato), notScrap (senza filamento o mai partita) e unknownScrap (dati mancanti). R-486.';
