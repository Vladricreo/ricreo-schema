-- R-486: costo del materiale scartato, una riga per stampa, per chi legge il DB
-- senza passare dall'app (Paperclip, gemello.ops_check_stampa).
--
-- È lo stesso calcolo del grafico «Costo scarti» (`waste-cost.ts` e
-- `run-pieces-sql.ts`, R-439 e R-486): il test `tests/pf-scrap-cost-view.test.ts`
-- confronta i due. Chi cambia l'uno cambia l'altro.
--
--  - "wasteGrams" / "wasteCost": scarti a fine stampa e a metà stampa insieme;
--  - "failureGrams" / "failureCost": la sola parte a metà stampa;
--  - "unpricedWasteGrams": grammi di materiali senza prezzo, fuori dal costo.
--
-- Costo = solo filamento, al prezzo dell'articolo. Si applica dopo la
-- 20261216120000 (v_pf_scrap_pieces).

CREATE OR REPLACE VIEW "print-farm"."v_pf_scrap_cost" AS
WITH part_bom_grams AS (
  SELECT first_choice."productPartId", SUM(first_choice."usedWeight")::NUMERIC AS "gramsPerPart"
  FROM (
    SELECT DISTINCT ON (ppm."productPartId", ppm."materialSpecId") ppm."productPartId", ppm."usedWeight"
    FROM "inventory"."ProductPartMaterial" ppm
    WHERE ppm."usedWeight" > 0
    ORDER BY ppm."productPartId", ppm."materialSpecId", ppm."priority" ASC, ppm."createdAt" ASC
  ) first_choice
  GROUP BY first_choice."productPartId"
),
file_plate_grams AS (
  SELECT fm."fileId", SUM(fm."usedWeight")::NUMERIC AS "plateGrams", COUNT(*)::INT AS "materialCount"
  FROM "print-farm"."ProjectFileMaterial" fm
  WHERE fm."usedWeight" > 0
  GROUP BY fm."fileId"
),
file_object_share AS (
  SELECT o."fileId", SUM(og."grams")::NUMERIC AS "objectGrams"
  FROM "print-farm"."ProjectFileObject" o
  CROSS JOIN LATERAL (
    SELECT SUM(e.value::NUMERIC) AS "grams"
    FROM jsonb_each_text(
      CASE WHEN jsonb_typeof(o."filamentGrams"::JSONB) = 'object'
        THEN o."filamentGrams"::JSONB ELSE '{}'::JSONB END
    ) e
  ) og
  WHERE NOT o."skippedInFile"
  GROUP BY o."fileId"
  HAVING BOOL_AND(jsonb_typeof(o."filamentGrams"::JSONB) = 'object')
),
runs AS NOT MATERIALIZED (
  SELECT
    r."id", r."finishedAt", r."status"::TEXT AS "status", r."assignmentId", r."fileId", r."spoolId",
    r."startedAt", r."printTimeMinutes", rp."good", rp."notGood", rp."scrap", rp."lostFailure",
    a."startPayload", g."materialCount", g."netConsumedGrams", g."gramsPerPart"
  FROM "print-farm"."PrintRun" r
  LEFT JOIN "print-farm"."PrinterAssignment" a ON a."id" = r."assignmentId"
  LEFT JOIN "print-farm"."ProductionJob" j ON j."id" = r."productionJobId"
  LEFT JOIN "print-farm"."ProjectThreeMFFile" f ON f."id" = r."fileId"
  LEFT JOIN "print-farm"."PrintRunMetrics" m ON m."printRunId" = r."id"
  LEFT JOIN LATERAL (
    SELECT
      COALESCE(SUM(hp."good"), 0)::INT AS "good",
      COALESCE(SUM(hp."good") FILTER (WHERE hp."printOutcome" = 'FINISHED'), 0)::INT AS "finishedGood",
      COALESCE(SUM(hp."notGood"), 0)::INT AS "notGood",
      COALESCE(SUM(hp."scrapEnd"), 0)::INT AS "scrap",
      COALESCE(SUM(hp."scrapMid"), 0)::INT AS "lostFailure"
    FROM "print-farm"."v_pf_scrap_pieces" hp
    WHERE hp."printRunId" = r."id"
  ) rp ON TRUE
  LEFT JOIN part_bom_grams bom
    ON bom."productPartId" = COALESCE(a."productPartId", j."productPartId", f."productPartId")
  LEFT JOIN file_plate_grams plate ON plate."fileId" = r."fileId"
  LEFT JOIN file_object_share fos ON fos."fileId" = r."fileId"
  CROSS JOIN LATERAL (
    SELECT
      GREATEST(
        LEAST(
          COALESCE(NULLIF(a."partsExpected", 0), NULLIF(r."expectedQuantity", 0), NULLIF(f."partCount", 0), rp."notGood"),
          COALESCE(NULLIF(f."partCount", 0), 2147483647)
        ),
        0
      ) AS "targetParts",
      CASE
        WHEN COALESCE(plate."plateGrams", 0) > 0 AND COALESCE(fos."objectGrams", 0) > 0
          THEN LEAST(1, fos."objectGrams" / plate."plateGrams")
        ELSE 1
      END::NUMERIC AS "objectShare"
  ) t
  CROSS JOIN LATERAL (
    SELECT
      CASE
        WHEN COALESCE(f."partCount", 0) > 0 THEN
          COALESCE(NULLIF(f."totalFilamentWeight", 0), plate."plateGrams") / f."partCount"
      END::NUMERIC AS "fileGramsPerPart",
      (
        COALESCE(
          NULLIF(f."totalFilamentWeight", 0),
          plate."plateGrams",
          CASE WHEN COALESCE(f."partCount", 0) > 0 THEN COALESCE(NULLIF(bom."gramsPerPart", 0), 0) * f."partCount" END,
          0
        )::NUMERIC
        * CASE
            WHEN COALESCE(f."partCount", 0) > 1 AND t."targetParts" < f."partCount"
              THEN t."targetParts"::NUMERIC / f."partCount"
            ELSE 1
          END
      ) AS "scaledPlateGrams"
  ) pw
  CROSS JOIN LATERAL (
    SELECT GREATEST(
      COALESCE(
        NULLIF(m."filamentUsedGrams", 0),
        NULLIF(m."lastSnapshotGrams", 0),
        pw."scaledPlateGrams" * LEAST(1, GREATEST(0, COALESCE(r."completionPercent", 0)::NUMERIC / 100))
      ),
      0
    )::NUMERIC AS "consumedGrams"
  ) cg
  CROSS JOIN LATERAL (
    SELECT
      cg."consumedGrams" * t."objectShare" AS "netConsumedGrams",
      COALESCE(
        CASE
          WHEN r."status"::TEXT = 'COMPLETED'
            AND cg."consumedGrams" > 0
            AND GREATEST(rp."finishedGood" + rp."scrap", t."targetParts") > 0
          THEN cg."consumedGrams" * t."objectShare" / GREATEST(rp."finishedGood" + rp."scrap", t."targetParts")
        END,
        NULLIF(pw."fileGramsPerPart" * t."objectShare", 0),
        NULLIF(bom."gramsPerPart", 0),
        0
      )::NUMERIC AS "gramsPerPart",
      plate."materialCount"
  ) g
  WHERE r."finishedAt" IS NOT NULL
    AND r."status"::TEXT IN ('COMPLETED', 'FAILED')
),
waste AS NOT MATERIALIZED (
  SELECT
    rw.*,
    rw."scrap"::NUMERIC * COALESCE(rw."gramsPerPart", 0) AS "scrapGrams",
    CASE
      WHEN rw."status" = 'FAILED'
        AND NOT (rw."startedAt" IS NULL AND COALESCE(rw."printTimeMinutes", 0) = 0)
        AND NOT (rw."good" > 0 AND rw."notGood" = 0)
      THEN GREATEST(
        rw."netConsumedGrams" - LEAST(rw."good"::NUMERIC * rw."gramsPerPart", rw."netConsumedGrams"),
        0
      )
      ELSE rw."lostFailure"::NUMERIC * COALESCE(rw."gramsPerPart", 0)
    END AS "failureGrams"
  FROM runs rw
),
material_rows AS NOT MATERIALIZED (
  SELECT
    rw."id" AS "printRunId", rw."finishedAt", rw."assignmentId", rw."spoolId", rw."startPayload",
    rw."materialCount", rw."scrapGrams" + rw."failureGrams" AS "wasteGrams", rw."failureGrams",
    fm."fileFilamentIndex", fm."materialId", fm."usedWeight",
    SUM(fm."usedWeight") OVER (PARTITION BY rw."id", rw."finishedAt") AS "fileUsedWeight"
  FROM waste rw
  JOIN "print-farm"."ProjectFileMaterial" fm ON fm."fileId" = rw."fileId"
  WHERE fm."usedWeight" > 0
  UNION ALL
  SELECT
    rw."id", rw."finishedAt", rw."assignmentId", rw."spoolId", rw."startPayload",
    rw."materialCount", rw."scrapGrams" + rw."failureGrams", rw."failureGrams",
    NULL::INT, NULL::UUID, NULL::NUMERIC, NULL::NUMERIC
  FROM waste rw
  WHERE rw."fileId" IS NULL
    OR NOT EXISTS (
      SELECT 1 FROM "print-farm"."ProjectFileMaterial" fm
      WHERE fm."fileId" = rw."fileId" AND fm."usedWeight" > 0
    )
),
priced AS NOT MATERIALIZED (
  SELECT
    mr."printRunId",
    mr."finishedAt",
    CASE
      WHEN COALESCE(mr."fileUsedWeight", 0) > 0 AND mr."usedWeight" IS NOT NULL THEN
        mr."wasteGrams" * (mr."usedWeight" / mr."fileUsedWeight")
      ELSE mr."wasteGrams"
    END * COALESCE(ledger."share", 1) AS "grams",
    CASE
      WHEN COALESCE(mr."fileUsedWeight", 0) > 0 AND mr."usedWeight" IS NOT NULL THEN
        mr."failureGrams" * (mr."usedWeight" / mr."fileUsedWeight")
      ELSE mr."failureGrams"
    END * COALESCE(ledger."share", 1) AS "midGrams",
    CASE
      WHEN i."price" > 0
        AND COALESCE(NULLIF(sw."weight", 0) * 1000, NULLIF(resolved."spoolInitialWeight", 0)) > 0
      THEN i."price" / COALESCE(NULLIF(sw."weight", 0) * 1000, NULLIF(resolved."spoolInitialWeight", 0))
    END AS "eurPerGram"
  FROM material_rows mr
  -- Variante davvero usata: le bobine del ledger, pesate per grammi (run mono-materiale).
  LEFT JOIN LATERAL (
    SELECT
      l_spool."itemId",
      l_spool."initialWeight" AS "spoolInitialWeight",
      l."netGrams" / SUM(l."netGrams") OVER () AS "share"
    FROM (
      SELECT c."spoolId", SUM(c."gramsUsed") AS "netGrams"
      FROM "print-farm"."PrintRunSpoolConsumption" c
      WHERE c."printRunId" = mr."printRunId"
        AND COALESCE(mr."materialCount", 1) <= 1
      GROUP BY c."spoolId"
      HAVING SUM(c."gramsUsed") > 0
    ) l
    JOIN "print-farm"."FilamentSpool" l_spool ON l_spool."id" = l."spoolId"
    WHERE l_spool."itemId" IS NOT NULL
  ) ledger ON TRUE
  LEFT JOIN LATERAL (
    SELECT COALESCE(fs."itemId", asp."itemId") AS "itemId", fs."initialWeight" AS "spoolInitialWeight"
    FROM "print-farm"."AssignmentSpoolPlan" asp
    LEFT JOIN "print-farm"."FilamentSpool" fs ON fs."id" = asp."spoolId"
    WHERE asp."assignmentId" = mr."assignmentId"
      AND mr."fileFilamentIndex" IS NOT NULL
      AND asp."fileFilamentIndex" = mr."fileFilamentIndex"
      AND asp."sequence" = 0
      AND asp."status"::TEXT IN ('LOADED', 'CONSUMED')
    LIMIT 1
  ) plan_item ON TRUE
  LEFT JOIN LATERAL (
    SELECT COALESCE(
      NULLIF(t.elem->>'targetItemId', '')::UUID,
      NULLIF(t.elem->>'suggestedItemId', '')::UUID
    ) AS "itemId"
    FROM jsonb_array_elements(
      CASE
        WHEN mr."startPayload" IS NULL THEN '[]'::JSONB
        WHEN jsonb_typeof((mr."startPayload")::JSONB -> 'materialTargets') = 'array'
          THEN (mr."startPayload")::JSONB -> 'materialTargets'
        ELSE '[]'::JSONB
      END
    ) AS t(elem)
    WHERE mr."fileFilamentIndex" IS NOT NULL
      AND NULLIF(t.elem->>'fileFilamentIndex', '')::INT = mr."fileFilamentIndex"
    LIMIT 1
  ) payload_item ON TRUE
  LEFT JOIN "print-farm"."FilamentSpool" run_spool ON run_spool."id" = mr."spoolId"
  CROSS JOIN LATERAL (
    SELECT
      COALESCE(
        ledger."itemId",
        plan_item."itemId",
        payload_item."itemId",
        CASE WHEN COALESCE(mr."materialCount", 1) <= 1 THEN run_spool."itemId" END,
        mr."materialId"
      ) AS "itemId",
      CASE
        WHEN ledger."itemId" IS NOT NULL THEN ledger."spoolInitialWeight"
        WHEN plan_item."spoolInitialWeight" IS NOT NULL THEN plan_item."spoolInitialWeight"
        WHEN COALESCE(mr."materialCount", 1) <= 1 THEN run_spool."initialWeight"
      END AS "spoolInitialWeight"
  ) resolved
  LEFT JOIN "inventory"."Item" i ON i."id" = resolved."itemId"
  LEFT JOIN "inventory"."StandardWeight" sw ON sw."id" = i."standardWeightId"
)
SELECT
  "printRunId",
  "finishedAt",
  SUM("grams")::NUMERIC AS "wasteGrams",
  COALESCE(SUM("grams" * "eurPerGram"), 0)::NUMERIC AS "wasteCost",
  SUM("midGrams")::NUMERIC AS "failureGrams",
  COALESCE(SUM("midGrams" * "eurPerGram"), 0)::NUMERIC AS "failureCost",
  COALESCE(SUM("grams") FILTER (WHERE "eurPerGram" IS NULL), 0)::NUMERIC AS "unpricedWasteGrams"
FROM priced
GROUP BY "printRunId", "finishedAt";

COMMENT ON VIEW "print-farm"."v_pf_scrap_cost" IS
  'Grammi ed euro di filamento scartato per stampa (fine stampa + metà stampa; failure* = sola metà stampa). Stesso calcolo del grafico Costo scarti. R-486.';
