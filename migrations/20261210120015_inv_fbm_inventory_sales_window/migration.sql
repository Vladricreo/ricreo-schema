-- Audit prestazioni 09/12/2026: v_fbm_inventory legge solo le vendite della finestra di 30 giorni.
-- Prima la join `m.date::date = ds.day` non poteva usare l'indice su Movement.date e leggeva tutte
-- le vendite dall'inizio (8.182 righe per tenerne circa 700): 55 ms di media su 3.989 letture.
-- Ora sales_window filtra `m.date` con gli stessi confini della serie di date, nel fuso della
-- sessione come faceva il cast `m.date::date`, e usa Movement_date_idx (circa 17 ms).
-- Risultato identico: controllato sul DB il 09/12 confrontando tutte le colonne di tutte le righe.
-- Stesse colonne, stessi tipi e stessi permessi (CREATE OR REPLACE). Sorgente leggibile in
-- Ricreo-Inventory/client/prisma/custom_migrations/sql/fbm_inventory_view.sql.
CREATE OR REPLACE VIEW inventory_views.v_fbm_inventory AS
WITH
params AS (
  SELECT
    COALESCE(
      (SELECT (s.value #>> '{}')::int
       FROM inventory."Settings" s
       WHERE s.name = 'FBM_OPTIMAL_STOCK_DAYS'),
      15
    ) AS optimal_stock_days,
    COALESCE(
      (SELECT (s.value #>> '{}')::int
       FROM inventory."Settings" s
       WHERE s.name = 'FBM_RESTOCK_TIME'),
      4
    ) AS restock_time
),

date_series AS (
  SELECT
    d::date AS day,
    ROW_NUMBER() OVER (ORDER BY d) AS day_idx
  FROM generate_series(
    (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome')::date - INTERVAL '29 days',
    (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome')::date,
    INTERVAL '1 day'
  ) AS d
),

fbm_skus AS (
  SELECT
    s.id          AS sku_id,
    s.code        AS sku_code,
    s."productId" AS product_id,
    s."currentStock" AS current_stock,
    s."doNotStock"   AS do_not_stock,
    s."minStock"     AS min_stock,
    p.name        AS product_name,
    p."imageUrl"  AS image,
    p.asin,
    p.cost,
    p."sellingPrice"
  FROM inventory."Sku" s
  JOIN inventory."Product" p ON p.id = s."productId"
  WHERE s.channel = 'FBM'
    AND s."isActive" = true
),

sales_window AS (
  SELECT
    m."skuId"       AS sku_id,
    m.date::date    AS day,
    SUM(m.quantity) AS units
  FROM inventory."Movement" m
  WHERE m.type = 'VENDITA'
    AND m."skuId" IS NOT NULL
    AND m.date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome')::date - 29)::timestamptz)
    AND m.date <  (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome')::date + 1)::timestamptz)
  GROUP BY m."skuId", m.date::date
),

daily_sales AS (
  SELECT
    fs.sku_id,
    ds.day_idx,
    COALESCE(sw.units, 0) AS units
  FROM fbm_skus fs
  CROSS JOIN date_series ds
  LEFT JOIN sales_window sw
    ON  sw.sku_id = fs.sku_id
    AND sw.day = ds.day
),

velocity AS (
  SELECT
    sku_id,
    CASE
      WHEN SUM(sqrt(day_idx)) > 0
      THEN (SUM(units::numeric * sqrt(day_idx)) / SUM(sqrt(day_idx)))
      ELSE 0
    END AS sales_velocity,
    json_agg(
      json_build_object('day', day_idx, 'units', units)
      ORDER BY day_idx
    ) AS sales_data
  FROM daily_sales
  GROUP BY sku_id
),

pending_production AS (
  SELECT
    po."skuId" AS sku_id,
    COUNT(*)::int AS pending_count,
    COALESCE(SUM(
      CASE
        WHEN po."productionStatus" = 'PRODUCED'
          THEN GREATEST(po."quantityToProduce", po."quantityProduced")
        ELSE GREATEST(po."quantityToProduce" - po."quantityProduced", 0)
      END
    ), 0)::int AS pending_qty
  FROM inventory."ProductOrder" po
  LEFT JOIN inventory."AssemblyOrder" ao ON ao.id = po."assemblyOrderId"
  WHERE po."productionStatus" <> 'CANCELLED'
    AND po."skuId" IS NOT NULL
    AND po."quantityToProduce" > 0
    AND NOT (
      po."productionStatus" = 'PRODUCED'
      AND ao.id IS NOT NULL
      AND (ao.status = 'ASSEMBLY_COMPLETED' OR ao."finishedAt" IS NOT NULL)
    )
    AND NOT (
      ao.id IS NOT NULL
      AND ao.status NOT IN ('ASSEMBLY_COMPLETED', 'CANCELLED')
    )
  GROUP BY po."skuId"
),

pending_assembly AS (
  SELECT
    ao."skuId" AS sku_id,
    COUNT(*)::int AS pending_count,
    COALESCE(SUM(GREATEST(ao."quantityToAssemble" - ao."quantityAssembled", 0)), 0)::int AS pending_qty
  FROM inventory."AssemblyOrder" ao
  WHERE ao.status NOT IN ('ASSEMBLY_COMPLETED', 'CANCELLED')
  GROUP BY ao."skuId"
),

pending_shipments AS (
  SELECT
    sl."skuId" AS sku_id,
    COALESCE(SUM(sl.quantity), 0)::int AS pending_qty
  FROM inventory."ShipmentLine" sl
  JOIN inventory."Shipment" sh ON sh.id = sl."shipmentId"
  WHERE sh."isShipped" = false
    AND sl."skuId" IS NOT NULL
  GROUP BY sl."skuId"
)

SELECT
  fs.sku_id                                                           AS id,
  fs.sku_code,
  fs.product_id,
  fs.product_name                                                     AS name,
  fs.image,
  COALESCE(fs.asin, '')                                               AS asin,
  fs.current_stock,
  COALESCE(psh.pending_qty, 0)                                        AS pending_shipments_qty,
  GREATEST(fs.current_stock - COALESCE(psh.pending_qty, 0), 0)        AS effective_stock,
  (COALESCE(fs.cost, 0) * fs.current_stock)::numeric(12,2)           AS valore_stock,
  fs."sellingPrice"::numeric(12,2)                                    AS price,
  ROUND(COALESCE(v.sales_velocity, 0)::numeric, 2)::numeric(12,2)    AS sales_velocity,
  CASE
    WHEN COALESCE(v.sales_velocity, 0) > 0
    THEN FLOOR(GREATEST(fs.current_stock - COALESCE(psh.pending_qty, 0), 0)::numeric / v.sales_velocity)::int
    ELSE NULL
  END AS stock_days,
  par.restock_time,
  CASE
    WHEN COALESCE(v.sales_velocity, 0) > 0
    THEN CEIL(v.sales_velocity * par.optimal_stock_days)::int
    ELSE 0
  END AS optimal_lot_size,
  CASE
    WHEN fs.do_not_stock = true
      THEN 'DO_NOT_STOCK'
    WHEN GREATEST(fs.current_stock - COALESCE(psh.pending_qty, 0), 0) = 0
         AND COALESCE(v.sales_velocity, 0) > 0
      THEN 'NOW'
    WHEN COALESCE(v.sales_velocity, 0) <= 0
      THEN 'NO'
    WHEN FLOOR(GREATEST(fs.current_stock - COALESCE(psh.pending_qty, 0), 0)::numeric / v.sales_velocity)
         <= par.restock_time
      THEN 'NOW'
    WHEN FLOOR(GREATEST(fs.current_stock - COALESCE(psh.pending_qty, 0), 0)::numeric / v.sales_velocity)
         <= par.restock_time * 3
      THEN 'SOON'
    WHEN FLOOR(GREATEST(fs.current_stock - COALESCE(psh.pending_qty, 0), 0)::numeric / v.sales_velocity)
         > par.optimal_stock_days * 1.2
      THEN 'OVERSTOCK'
    ELSE 'NO'
  END AS restock_action,
  COALESCE(v.sales_data, '[]'::json)                                 AS sales_data,
  COALESCE(pp.pending_count, 0)                                       AS pending_production_count,
  COALESCE(pp.pending_qty, 0)                                         AS pending_production_qty,
  COALESCE(pa.pending_count, 0)                                       AS pending_assembly_count,
  COALESCE(pa.pending_qty, 0)                                         AS pending_assembly_qty,
  fs.min_stock,
  fs.do_not_stock
FROM fbm_skus fs
CROSS JOIN params par
LEFT JOIN velocity v             ON v.sku_id  = fs.sku_id
LEFT JOIN pending_production pp  ON pp.sku_id = fs.sku_id
LEFT JOIN pending_assembly pa    ON pa.sku_id = fs.sku_id
LEFT JOIN pending_shipments psh  ON psh.sku_id = fs.sku_id;
