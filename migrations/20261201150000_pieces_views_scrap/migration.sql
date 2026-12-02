-- F2 della fonte unica dei pezzi (R-345, R-346, decisione dell'utente del 01/12):
-- le viste KPI della dashboard leggono i pezzi dalle righe degli scarichi
-- ("print-farm".v_pf_harvest_pieces, migrazione 20261201120000) e non più da
-- PrintRun.quantitySuccess/quantityFailed, che si toglieranno in F3.
--
-- Regole dell'esito della stampa:
--  - non buoni di una stampa finita (FINISHED) = scarti: entrano nel tasso;
--  - non buoni di una stampa fallita (FAILED) = persi per guasto: fuori dal
--    tasso, in una colonna nuova "lostFailureQty" in fondo;
--  - annullate e mai partite: né scarti né persi per guasto.
-- Prima "failedQty" stimava i pezzi delle FAILED (partCount × completionPercent).
--
-- Stesse colonne in uscita, stessi nomi e tipi (CREATE OR REPLACE): cambia il
-- significato di "failedQty" / "failureRatePct" / "scrappedQty" (solo scarti
-- delle stampe finite) e si aggiunge "lostFailureQty" in fondo. Nessun permesso
-- da ridare (CREATE OR REPLACE li conserva, anche quello di planner_metriche).
-- v_pf_kpi_totals_30d non legge più r.*: in F3 non blocca il DROP delle colonne.
-- Stessa definizione in client/prisma/sql-runs/print_farm_views.sql.

-- ----------------------------------------------------------------------------
-- v_pf_kpi_totals_30d
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW "print_farm_views"."v_pf_kpi_totals_30d" AS
WITH cost_cfg AS (
  SELECT
    COALESCE( (s."settings"->>'value')::NUMERIC, 0.25 ) AS cost_per_kwh
  FROM "print-farm"."Settings" s
  WHERE s."settingsname" = 'energy_cost'
    AND s."settingstype" = 'COST_PER_KWH'
  LIMIT 1
),
energy_30d AS (
  SELECT
    COALESCE(SUM(e."kwh")::NUMERIC, 0) AS kwh
  FROM "print-farm"."PrinterEnergyDailySlice" e
  WHERE e."day" >= (CURRENT_DATE - INTERVAL '29 days')::DATE
),
runs_30d AS (
  SELECT
    r."printTimeMinutes",
    COALESCE(rp."good", 0) AS "good",
    COALESCE(rp."finishedGood", 0) AS "finishedGood",
    COALESCE(rp."scrap", 0) AS "scrap",
    COALESCE(rp."lostFailure", 0) AS "lostFailure"
  FROM "print-farm"."PrintRun" r
  LEFT JOIN LATERAL (
    SELECT
      SUM(hp."good") AS "good",
      SUM(hp."good") FILTER (WHERE hp."printOutcome" = 'FINISHED') AS "finishedGood",
      SUM(hp."scrap") AS "scrap",
      SUM(hp."lostFailure") AS "lostFailure"
    FROM "print-farm"."v_pf_harvest_pieces" hp
    WHERE hp."printRunId" = r."id"
  ) rp ON TRUE
  WHERE r."finishedAt" >= NOW() - INTERVAL '30 days'
    AND r."status" IN ('COMPLETED', 'FAILED')
)
SELECT
  COALESCE(COUNT(*)::INT, 0) AS "printsCount",
  COALESCE(SUM(r."good")::INT, 0) AS "successQty",
  COALESCE(SUM(r."scrap")::INT, 0) AS "failedQty",
  CASE
    WHEN COALESCE(SUM(r."finishedGood") + SUM(r."scrap"), 0) = 0 THEN 0
    ELSE ROUND(
      (SUM(r."scrap")::NUMERIC / NULLIF(SUM(r."finishedGood") + SUM(r."scrap"), 0)) * 100,
      2
    )
  END AS "failureRatePct",
  COALESCE(ROUND(AVG(r."printTimeMinutes")::NUMERIC, 2), 0) AS "avgPrintTimeMin",
  COALESCE(ROUND((SELECT kwh FROM energy_30d), 3), 0) AS "kwh",
  COALESCE(ROUND((SELECT kwh FROM energy_30d) * (SELECT cost_per_kwh FROM cost_cfg), 2), 0) AS "energyCost",
  COALESCE(SUM(r."lostFailure")::INT, 0) AS "lostFailureQty"
FROM runs_30d r;

COMMENT ON VIEW "print_farm_views"."v_pf_kpi_totals_30d" IS
  'KPI aggregati print farm ultimi 30 giorni (stampe chiuse nei 30 giorni). Pezzi dalle righe degli scarichi (v_pf_harvest_pieces, R-345): successQty = buoni, failedQty = scarti delle stampe finite, failureRatePct = scarti / pezzi delle stampe finite, lostFailureQty = persi per guasto delle stampe fallite (fuori dal tasso). Annullate e mai partite non contano (R-346).';

-- ----------------------------------------------------------------------------
-- v_pf_prints_daily_90d
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW "print_farm_views"."v_pf_prints_daily_90d" AS
WITH date_series AS (
  SELECT generate_series(
    (CURRENT_DATE - INTERVAL '89 days')::DATE,
    CURRENT_DATE,
    '1 day'::INTERVAL
  )::DATE AS day
),
daily_parts AS (
  SELECT
    DATE(r."finishedAt") AS day,
    COALESCE(SUM(rp."good"), 0)::INT AS success_qty,
    COALESCE(SUM(rp."scrap"), 0)::INT AS failed_qty,
    COALESCE(SUM(rp."lostFailure"), 0)::INT AS lost_failure_qty
  FROM "print-farm"."PrintRun" r
  LEFT JOIN LATERAL (
    SELECT
      SUM(hp."good") AS "good",
      SUM(hp."scrap") AS "scrap",
      SUM(hp."lostFailure") AS "lostFailure"
    FROM "print-farm"."v_pf_harvest_pieces" hp
    WHERE hp."printRunId" = r."id"
  ) rp ON TRUE
  WHERE r."finishedAt" >= (CURRENT_DATE - INTERVAL '89 days')::TIMESTAMP
    AND r."status" IN ('COMPLETED', 'FAILED')
  GROUP BY DATE(r."finishedAt")
),
daily_energy AS (
  SELECT
    e."day" AS day,
    COALESCE(SUM(e."kwh")::NUMERIC, 0) AS kwh
  FROM "print-farm"."PrinterEnergyDailySlice" e
  WHERE e."day" >= (CURRENT_DATE - INTERVAL '89 days')::DATE
  GROUP BY e."day"
)
SELECT
  ds.day,
  COALESCE(dp.success_qty, 0) AS "successQty",
  COALESCE(dp.failed_qty, 0) AS "failedQty",
  COALESCE(ROUND(de.kwh, 3), 0) AS "kwh",
  COALESCE(dp.lost_failure_qty, 0) AS "lostFailureQty"
FROM date_series ds
LEFT JOIN daily_parts dp ON dp.day = ds.day
LEFT JOIN daily_energy de ON de.day = ds.day
ORDER BY ds.day;

COMMENT ON VIEW "print_farm_views"."v_pf_prints_daily_90d" IS
  'Pezzi giornalieri (giorno di fine della stampa) dalle righe degli scarichi: successQty = buoni, failedQty = scarti delle stampe finite, lostFailureQty = persi per guasto (R-346); kWh farm (PrinterEnergyDailySlice), trend 90 giorni.';

-- ----------------------------------------------------------------------------
-- v_pf_failures_by_reason_30d
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW "print_farm_views"."v_pf_failures_by_reason_30d" AS
WITH runs_pieces AS (
  SELECT
    pr."printerId",
    COALESCE(rp."scrap", 0)::INT AS "scrap",
    COALESCE(rp."lostFailure", 0)::INT AS "lostFailure"
  FROM "print-farm"."PrintRun" pr
  LEFT JOIN LATERAL (
    SELECT
      SUM(hp."scrap") AS "scrap",
      SUM(hp."lostFailure") AS "lostFailure"
    FROM "print-farm"."v_pf_harvest_pieces" hp
    WHERE hp."printRunId" = pr."id"
  ) rp ON TRUE
  WHERE pr."finishedAt" >= NOW() - INTERVAL '30 days'
)
SELECT
  p."name" AS "reason",
  COALESCE(SUM(rs."scrap"), 0)::INT AS "scrappedQty",
  COUNT(*) FILTER (WHERE rs."scrap" > 0)::INT AS "eventsCount",
  COALESCE(SUM(rs."lostFailure"), 0)::INT AS "lostFailureQty"
FROM runs_pieces rs
JOIN "print-farm"."Printer" p ON p."id" = rs."printerId"
WHERE rs."scrap" > 0 OR rs."lostFailure" > 0
GROUP BY p."name"
ORDER BY "scrappedQty" DESC;

COMMENT ON VIEW "print_farm_views"."v_pf_failures_by_reason_30d" IS
  'Top stampanti per pezzi scartati ultimi 30 giorni, dalle righe degli scarichi: scrappedQty = scarti delle stampe finite, eventsCount = stampe con scarti, lostFailureQty = persi per guasto delle stampe fallite (R-346). Il campo reason contiene il nome stampante.';
