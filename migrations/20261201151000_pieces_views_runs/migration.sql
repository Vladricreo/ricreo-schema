-- ============================================================================
-- F2 della fonte unica dei pezzi (R-345, R-346, SCA-24): il ledger varianti per
-- set legge i pezzi dagli scarichi, non dai contatori.
--
-- Prima `v_pf_run_variant` prendeva i pezzi buoni della run da
-- `PrintRun."quantitySuccess"`, che cresce solo quando lo scarico trova la run
-- (4.004 run su 25.612 senza scarico collegato al 01/12), e
-- `v_pf_group_variant_ledger` il fatto del job da `ProductionJob."quantityPrinted"`.
-- Ora:
--   - `qs` = pezzi buoni delle righe degli scarichi collegati alla run
--     (`PrinterHarvest."printRunId"`, come `v_pf_run_pieces`);
--   - `harvested` (colonna nuova) = la run ha almeno uno scarico collegato;
--     le righe OPEN (pezzi in volo) sono le run senza scarico e senza buoni:
--     una run scaricata tutta scarti non è più «in volo»;
--   - `quantityPrinted` del ledger = buoni del job dalle righe
--     (`v_pf_job_pieces.good`, rettifiche dei job storici comprese).
-- Sottoquery correlate e non join con le viste aggregate: così il filtro per
-- job/ordine continua a scendere fino agli indici (PrinterHarvest_printRunId_idx,
-- PrinterHarvestLine_harvestId_idx, PrinterHarvestLine_productionJobId_idx).
--
-- Solo viste, nessun dato toccato. Da applicare dopo 20261201120000 e prima
-- del deploy del codice F2 (il codice non legge colonne nuove: l'ordine conta
-- solo per avere i numeri giusti). Le righe degli scarichi vecchi le crea la
-- bonifica di F1: prima della bonifica i pezzi delle run vecchie qui sono 0.
-- ============================================================================

DROP VIEW IF EXISTS "print_farm_views"."v_pf_group_variant_ledger";
DROP VIEW IF EXISTS "print_farm_views"."v_pf_run_variant";

CREATE VIEW "print_farm_views"."v_pf_run_variant" AS
SELECT ranked.*
FROM (
  SELECT cons.*,
         ROW_NUMBER() OVER (
           PARTITION BY cons.job_id, cons.order_id, cons.run_id, COALESCE(cons.spec_id, cons.item_id)
           ORDER BY cons.grams DESC, cons.item_id
         ) AS rn
  FROM (
    SELECT pr.id AS run_id,
           j.id AS job_id,
           j."productOrderId" AS order_id,
           pr."assignmentId" AS assignment_id,
           (
             SELECT coalesce(sum(hl."partsAccepted"), 0)
             FROM "print-farm"."PrinterHarvest" h
             JOIN "print-farm"."PrinterHarvestLine" hl ON hl."harvestId" = h.id
             WHERE h."printRunId" = pr.id
           )::int AS qs,
           pr.status::text AS run_status,
           fs."itemId" AS item_id,
           it."itemSpecId" AS spec_id,
           SUM(c."gramsUsed")::float8 AS grams,
           EXISTS (
             SELECT 1 FROM "print-farm"."PrinterHarvest" h WHERE h."printRunId" = pr.id
           ) AS harvested
    FROM "print-farm"."ProductionJob" j
    JOIN "print-farm"."PrintRun" pr ON pr."productionJobId" = j.id
    JOIN "print-farm"."PrintRunSpoolConsumption" c ON c."printRunId" = pr.id
    JOIN "print-farm"."FilamentSpool" fs ON fs.id = c."spoolId"
    LEFT JOIN "inventory"."Item" it ON it.id = fs."itemId"
    WHERE c."gramsUsed" > 0
      AND fs."itemId" IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM "print-farm"."ProjectFileMaterial" pfm
        WHERE pfm."fileId" = pr."fileId"
          AND pfm."materialId" = fs."itemId"
          AND pfm."brandLocked" = TRUE
      )
    GROUP BY pr.id, j.id, j."productOrderId", pr."assignmentId",
             pr.status, fs."itemId", it."itemSpecId"
  ) cons
) ranked;

CREATE VIEW "print_farm_views"."v_pf_group_variant_ledger" AS
SELECT 'DONE'::text AS "kind",
       r.job_id AS "jobId",
       r.order_id AS "productOrderId",
       r.spec_id AS "specId",
       r.item_id AS "itemId",
       NULL::uuid AS "assignmentId",
       SUM(r.grams)::float8 AS "grams",
       SUM(CASE WHEN r.rn = 1 AND r.qs > 0 THEN r.qs ELSE 0 END)::int AS "pieces",
       j."productPartId" AS "productPartId",
       j.status::text AS "jobStatus",
       pp."quantityNeeded" AS "quantityNeeded",
       (
         SELECT coalesce(sum(hl."partsAccepted"), 0)
         FROM "print-farm"."PrinterHarvestLine" hl
         WHERE hl."productionJobId" = j.id
       )::int AS "quantityPrinted",
       j.quantity AS "quantity"
FROM "print_farm_views"."v_pf_run_variant" r
JOIN "print-farm"."ProductionJob" j ON j.id = r.job_id
LEFT JOIN "inventory"."ProductPart" pp ON pp.id = j."productPartId"
GROUP BY r.job_id, r.order_id, r.spec_id, r.item_id, j.id, j."productPartId", j.status,
         pp."quantityNeeded", j.quantity
UNION ALL
SELECT 'OPEN'::text,
       r.job_id,
       r.order_id,
       r.spec_id,
       r.item_id,
       r.assignment_id,
       r.grams,
       0,
       NULL::uuid,
       NULL::text,
       NULL::int,
       NULL::int,
       NULL::int
FROM "print_farm_views"."v_pf_run_variant" r
WHERE r.rn = 1
  AND r.qs = 0
  AND NOT r.harvested
  AND r.assignment_id IS NOT NULL
  AND r.run_status IN ('PENDING', 'IN_PROGRESS', 'COMPLETED');
