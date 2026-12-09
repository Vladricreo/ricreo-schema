-- Giorni di Roma nelle viste mostrate dall'app [utente 09/12: «usiamo italiana per ora, almeno nelle viste ui»,
-- poi «Yes, switch them»] (R-399, S-441). Il DB gira in UTC: CURRENT_DATE e `AT TIME ZONE 'UTC'` davano il giorno
-- UTC, e i movimenti tra mezzanotte e l'una (le due d'estate) finivano nel giorno prima.
--   v_fba_inventory: «oggi» di Roma per i 30 giorni di vendite, i 90 dello storico e i 2 giorni delle
--     spedizioni in viaggio (da mezzanotte di Roma).
--   v_item_consumption_demand, v_item_spec_consumption_demand, v_product_part_consumption_demand: giorno del
--     movimento e «oggi» di Roma (età dei movimenti, primo uso, finestre stagionali).
--   v_product_labor_time_stats: mesi di Roma per la media mensile.
-- Corpo preso dalla definizione in produzione del 09/12 (pg_get_viewdef), cambiate solo le espressioni di data.
-- Stesse colonne e stessi tipi: CREATE OR REPLACE tiene i permessi. Sorgenti leggibili in Ricreo-Inventory/client/
-- prisma/custom_migrations/sql (fba_inventory_view.sql, consumption_demand_views.sql, product_cost_views.sql).
CREATE OR REPLACE VIEW inventory_views.v_fba_inventory AS
WITH params AS (
         SELECT COALESCE(( SELECT (s.value #>> '{}'::text[])::integer AS int4
                   FROM inventory."Settings" s
                  WHERE s.name = 'AMAZON_OPTIMAL_STOCK_DAYS'::inventory."SettingsName"), 30) AS optimal_stock_days,
            COALESCE(( SELECT (s.value #>> '{}'::text[])::integer AS int4
                   FROM inventory."Settings" s
                  WHERE s.name = 'AMAZON_RESTOCK_TIME'::inventory."SettingsName"), 15) AS restock_time,
            COALESCE(( SELECT NULLIF((s.value #>> '{}'::text[])::numeric, 0::numeric) AS "nullif"
                   FROM inventory."Settings" s
                  WHERE s.name = 'AMAZON_EOQ_MAX_FACTOR'::inventory."SettingsName"), 1.5) AS eoq_max_factor,
            COALESCE(( SELECT (s.value #>> '{}'::text[])::integer AS int4
                   FROM inventory."Settings" s
                  WHERE s.name = 'AMAZON_SAFETY_STOCK_DAYS'::inventory."SettingsName"), 14) AS safety_stock_days
        ), cost_settings AS (
         SELECT COALESCE(( SELECT NULLIF((s.value #>> '{}'::text[])::numeric, 0::numeric) AS "nullif"
                   FROM inventory."Settings" s
                  WHERE s.name = 'AMAZON_ORDER_FIXED_COST'::inventory."SettingsName"), 50.0) AS fixed_order_cost,
            COALESCE(( SELECT NULLIF((s.value #>> '{}'::text[])::numeric, 0::numeric) AS "nullif"
                   FROM inventory."Settings" s
                  WHERE s.name = 'AMAZON_STORAGE_FEE_LOW'::inventory."SettingsName"), 27.54) AS fee_low,
            COALESCE(( SELECT NULLIF((s.value #>> '{}'::text[])::numeric, 0::numeric) AS "nullif"
                   FROM inventory."Settings" s
                  WHERE s.name = 'AMAZON_STORAGE_FEE_HIGH'::inventory."SettingsName"), 52.2) AS fee_high
        ), constants AS (
         SELECT cost_settings.fixed_order_cost,
            cost_settings.fee_low * 9::numeric + cost_settings.fee_high * 3::numeric AS annual_storage_cost
           FROM cost_settings
        ), date_series AS (
         SELECT d_1.d::date AS day,
            row_number() OVER (ORDER BY d_1.d) AS day_idx
           FROM generate_series(((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - '29 days'::interval, ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date)::timestamp without time zone, '1 day'::interval) d_1(d)
        ), daily_sales AS (
         SELECT ap_1.id AS ap_id,
            ds.day_idx,
            COALESCE(asd."unitsSold", 0) AS units
           FROM inventory."AmazonProduct" ap_1
             CROSS JOIN date_series ds
             LEFT JOIN inventory."AmazonSalesData" asd ON asd."fbaProductId" = ap_1.id AND asd.date = ds.day
        ), velocity AS (
         SELECT daily_sales.ap_id,
                CASE
                    WHEN sum(sqrt(daily_sales.day_idx::double precision)) > 0::double precision THEN sum(daily_sales.units::numeric::double precision * sqrt(daily_sales.day_idx::double precision)) / sum(sqrt(daily_sales.day_idx::double precision))
                    ELSE 0::double precision
                END AS sales_velocity,
            json_agg(json_build_object('day', daily_sales.day_idx, 'units', daily_sales.units) ORDER BY daily_sales.day_idx) AS sales_data
           FROM daily_sales
          GROUP BY daily_sales.ap_id
        ), historical AS (
         SELECT asd."fbaProductId" AS ap_id,
            sum(GREATEST(asd."unitsSold", 0))::numeric / 90.0 AS historical_velocity
           FROM inventory."AmazonSalesData" asd
          WHERE asd.date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - '90 days'::interval)
          GROUP BY asd."fbaProductId"
        ), sku_agg AS (
         SELECT ap_1.id AS ap_id,
            array_agg(DISTINCT s.code) FILTER (WHERE s.code IS NOT NULL) AS codes
           FROM inventory."AmazonProduct" ap_1
             LEFT JOIN inventory."Product" prod_1 ON prod_1.id = ap_1."productItemId"
             LEFT JOIN inventory."Sku" s ON s.id = ap_1."skuId" OR s."productId" = prod_1.id
          GROUP BY ap_1.id
        ), pending_fba_shipments AS (
         SELECT ap_1.id AS ap_id,
            COALESCE(sum(m.quantity), 0::bigint)::integer AS in_transit_qty
           FROM inventory."Movement" m
             JOIN inventory."AmazonProduct" ap_1 ON ap_1."skuId" = m."skuId"
          WHERE m.type = 'VENDITA'::inventory."MovementType" AND m.date >= (((((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 2)::timestamp without time zone) AT TIME ZONE 'Europe/Rome'::text)
          GROUP BY ap_1.id
        ), demand AS (
         SELECT ap_1.id AS ap_id,
                CASE
                    WHEN (ap_1."quantityTotal" + COALESCE(pfs_1.in_transit_qty, 0)) <= 0 THEN GREATEST(COALESCE(v_1.sales_velocity, 0::double precision), COALESCE(h.historical_velocity, 0::numeric)::double precision)
                    ELSE COALESCE(v_1.sales_velocity, 0::double precision)
                END AS demand_velocity
           FROM inventory."AmazonProduct" ap_1
             LEFT JOIN velocity v_1 ON v_1.ap_id = ap_1.id
             LEFT JOIN historical h ON h.ap_id = ap_1.id
             LEFT JOIN pending_fba_shipments pfs_1 ON pfs_1.ap_id = ap_1.id
        )
 SELECT ap.id,
    COALESCE(sa.codes, ARRAY[]::text[]) AS sku_codes,
    COALESCE(prod.asin, sku.asin, ''::text) AS asin,
    COALESCE(prod.name, 'Prodotto Mancante'::text) AS name,
    prod."imageUrl" AS image,
    ap."fulfillmentType"::text AS type,
    ap."quantityTotal" AS quantity_total,
    ap."quantityInbound" AS quantity_inbound,
    ap."quantityTransfer" AS quantity_transfer,
    ap."quantityAvailable" AS quantity_available,
    ap."quantityReserved" AS quantity_reserved,
    ap.price,
    (COALESCE(prod.cost, 0::numeric) * ap."quantityTotal"::numeric)::numeric(12,2) AS valore_stock,
    round(COALESCE(d.demand_velocity, 0::double precision)::numeric, 2)::numeric(12,2) AS sales_velocity,
    COALESCE(pfs.in_transit_qty, 0) AS in_transit_qty,
        CASE
            WHEN COALESCE(d.demand_velocity, 0::double precision) > 0::double precision THEN floor((ap."quantityTotal" + COALESCE(pfs.in_transit_qty, 0))::numeric::double precision / d.demand_velocity)::integer
            ELSE 9999
        END AS stock_days,
    par.restock_time,
        CASE
            WHEN lot.cost_cap IS NOT NULL AND lot.target > lot.cost_cap THEN lot.cost_cap
            ELSE lot.target
        END AS optimal_lot_size,
    COALESCE(lot.cost_cap IS NOT NULL AND lot.target > lot.cost_cap, false) AS lot_capped_by_cost,
    saf.safety_stock_days,
    saf.amazon_pan_eu,
        CASE
            WHEN COALESCE(d.demand_velocity, 0::double precision) <= 0::double precision THEN 'NO'::text
            WHEN floor((ap."quantityTotal" + COALESCE(pfs.in_transit_qty, 0))::numeric::double precision / d.demand_velocity) <= (par.restock_time + saf.safety_stock_days)::double precision THEN 'NOW'::text
            WHEN floor((ap."quantityTotal" + COALESCE(pfs.in_transit_qty, 0))::numeric::double precision / d.demand_velocity) <= (par.restock_time::numeric * 1.5 + saf.safety_stock_days::numeric)::double precision THEN 'SOON'::text
            WHEN floor((ap."quantityTotal" + COALESCE(pfs.in_transit_qty, 0))::numeric::double precision / d.demand_velocity) > ((par.optimal_stock_days + saf.safety_stock_days)::numeric * 1.2)::double precision THEN 'OVERSTOCK'::text
            ELSE 'NO'::text
        END AS restock_action,
    COALESCE(v.sales_data, '[]'::json) AS sales_data,
    ap."listingStatus"::text AS listing_status,
    ap."inboundShipment" AS inbound_shipment,
    ap."orderStatus"::text AS order_status,
    ap."restockDate" AS restock_date
   FROM inventory."AmazonProduct" ap
     CROSS JOIN params par
     CROSS JOIN constants c
     LEFT JOIN inventory."Product" prod ON prod.id = ap."productItemId"
     LEFT JOIN inventory."Sku" sku ON sku.id = ap."skuId"
     LEFT JOIN inventory."Dimensions" dim ON dim.id = COALESCE(sku."dimensionsId", ap."dimensionsId")
     LEFT JOIN velocity v ON v.ap_id = ap.id
     LEFT JOIN demand d ON d.ap_id = ap.id
     LEFT JOIN sku_agg sa ON sa.ap_id = ap.id
     LEFT JOIN pending_fba_shipments pfs ON pfs.ap_id = ap.id
     CROSS JOIN LATERAL ( SELECT COALESCE(sku."amazonPanEu", false) AS amazon_pan_eu,
                CASE
                    WHEN COALESCE(sku."amazonPanEu", false) THEN GREATEST(par.safety_stock_days, 14)
                    ELSE GREATEST(par.safety_stock_days, 0)
                END AS safety_stock_days) saf
     CROSS JOIN LATERAL ( SELECT
                CASE
                    WHEN COALESCE(d.demand_velocity, 0::double precision) > 0::double precision AND COALESCE(dim.width, 0::numeric) > 0::numeric AND COALESCE(dim.height, 0::numeric) > 0::numeric AND COALESCE(dim.depth, 0::numeric) > 0::numeric THEN ceil(NULLIF(round(sqrt(c.fixed_order_cost::double precision * d.demand_velocity * 365.0::double precision / NULLIF(c.annual_storage_cost * (dim.width * dim.height * dim.depth / 1000000000.0) / 2.0, 0::numeric)::double precision)), 0::double precision) * par.eoq_max_factor::double precision)::integer
                    ELSE NULL::integer
                END AS eoq_cap) eoq
     CROSS JOIN LATERAL ( SELECT
                CASE
                    WHEN COALESCE(d.demand_velocity, 0::double precision) > 0::double precision THEN ceil(d.demand_velocity * par.optimal_stock_days::double precision)::integer
                    ELSE 0
                END AS target,
                CASE
                    WHEN eoq.eoq_cap IS NULL THEN NULL::integer
                    WHEN saf.amazon_pan_eu THEN GREATEST(eoq.eoq_cap, ceil(d.demand_velocity * GREATEST(0, 2 * (28 - saf.safety_stock_days))::double precision)::integer)
                    ELSE eoq.eoq_cap
                END AS cost_cap) lot
  WHERE ap."fulfillmentType"::text = 'FBA'::text;

CREATE OR REPLACE VIEW inventory_views.v_item_consumption_demand AS
WITH params AS (
         SELECT GREATEST(COALESCE(( SELECT
                        CASE
                            WHEN s.value IS NULL THEN 30
                            WHEN jsonb_typeof(s.value) = 'number'::text THEN s.value::text::integer
                            WHEN s.value ? 'days'::text THEN (s.value ->> 'days'::text)::integer
                            WHEN s.value::text ~ '^[0-9]+$'::text THEN s.value::text::integer
                            ELSE 30
                        END AS "case"
                   FROM inventory."Settings" s
                  WHERE s.name = 'STOCK_THRESHOLD'::inventory."SettingsName"
                 LIMIT 1), 30), 1) AS threshold_days
        ), per_item_movements AS (
         SELECT m."itemId" AS item_id,
            m.quantity,
            m.date,
            ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - (m.date AT TIME ZONE 'Europe/Rome'::text)::date AS days_ago
           FROM inventory."Movement" m
             CROSS JOIN params p
          WHERE m."itemId" IS NOT NULL AND (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"])) AND m.date >= (CURRENT_TIMESTAMP - ((p.threshold_days::text || ' days'::text)::interval))
        ), first_use AS (
         SELECT m."itemId" AS item_id,
            min((m.date AT TIME ZONE 'Europe/Rome'::text)::date) AS first_day
           FROM inventory."Movement" m
          WHERE m."itemId" IS NOT NULL AND (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"]))
          GROUP BY m."itemId"
        ), bucket_sums AS (
         SELECT pm.item_id,
            sum(
                CASE
                    WHEN pm.days_ago >= 0 AND pm.days_ago < 7 THEN pm.quantity
                    ELSE 0
                END)::numeric AS s_recent,
            count(*)::integer AS movement_count,
            sum(pm.quantity) AS total_consumption,
            ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - min((pm.date AT TIME ZONE 'Europe/Rome'::text)::date) + 1 AS oldest_age_days
           FROM per_item_movements pm
          GROUP BY pm.item_id
        ), weighted_raw AS (
         SELECT bs.item_id,
            bs.movement_count,
            bs.total_consumption,
            bs.oldest_age_days,
            bs.s_recent,
            GREATEST(7, LEAST(p.threshold_days, ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - fu.first_day + 1)) AS obs_days,
            bs.total_consumption > 0 AND bs.oldest_age_days >= 7 AND bs.movement_count >= 3 AS is_reliable
           FROM bucket_sums bs
             CROSS JOIN params p
             JOIN first_use fu ON fu.item_id = bs.item_id
        ), weighted_calc AS (
         SELECT wr.item_id,
            wr.movement_count,
            wr.total_consumption,
            wr.obs_days AS effective_days,
                CASE
                    WHEN wr.total_consumption <= 0 THEN 0::numeric
                    ELSE wr.total_consumption::numeric / wr.obs_days::numeric
                END AS daily_consumption_simple,
            wr.is_reliable,
                CASE
                    WHEN wr.is_reliable AND wr.total_consumption > 0 THEN 0.75 * (wr.total_consumption::numeric / wr.obs_days::numeric) + 0.25 * (wr.s_recent / LEAST(7, wr.obs_days)::numeric)
                    ELSE 0::numeric
                END AS daily_consumption_weighted
           FROM weighted_raw wr
        ), pending_assembly AS (
         SELECT ao.id,
            ao."productId" AS product_id,
            ao."skuId" AS sku_id,
            GREATEST(ao."quantityToAssemble" - ao."quantityAssembled", 0)::numeric AS remain
           FROM inventory."AssemblyOrder" ao
          WHERE (ao.status <> ALL (ARRAY['ASSEMBLY_COMPLETED'::inventory."AssemblyStatus", 'CANCELLED'::inventory."AssemblyStatus"])) AND GREATEST(ao."quantityToAssemble" - ao."quantityAssembled", 0) > 0
        ), assembly_lines AS (
         SELECT ri.item_id,
            sum(c.quantity::numeric * pa.remain) AS qty
           FROM pending_assembly pa
             JOIN inventory."ProductToComponent" c ON c."productId" = pa.product_id AND c.priority = 0 AND (c."skuId" IS NULL OR c."skuId" = pa.sku_id)
             JOIN inventory_views.v_item_spec_resolved ri ON ri.spec_id = c."itemSpecId"
          GROUP BY ri.item_id
        UNION ALL
         SELECT ri.item_id,
            sum(p.quantity::numeric * pa.remain) AS qty
           FROM pending_assembly pa
             JOIN inventory."ProductToPackage" p ON p."productId" = pa.product_id AND p.priority = 0 AND (p."skuId" IS NULL OR p."skuId" = pa.sku_id)
             JOIN inventory_views.v_item_spec_resolved ri ON ri.spec_id = p."itemSpecId"
          GROUP BY ri.item_id
        UNION ALL
         SELECT ri.item_id,
            sum(u.quantity::numeric * pa.remain) AS qty
           FROM pending_assembly pa
             JOIN inventory."ProductToUtility" u ON u."productId" = pa.product_id AND u.priority = 0 AND (u."skuId" IS NULL OR u."skuId" = pa.sku_id)
             JOIN inventory_views.v_item_spec_resolved ri ON ri.spec_id = u."itemSpecId"
          GROUP BY ri.item_id
        ), assembly_demand_by_item AS (
         SELECT assembly_lines.item_id,
            sum(assembly_lines.qty) AS demand_qty
           FROM assembly_lines
          GROUP BY assembly_lines.item_id
        ), production_demand_by_item AS (
         SELECT r.item_id,
            sum(
                CASE
                    WHEN r.kind = 'Material'::text THEN
                    CASE
                        WHEN (COALESCE(i_1.weight, sw.weight, 0::numeric) * 1000::numeric) > 0::numeric THEN ceil(r.quantity_needed_remaining / (COALESCE(i_1.weight, sw.weight, 0::numeric) * 1000::numeric))
                        ELSE 0::numeric
                    END
                    ELSE r.quantity_needed_remaining
                END)::integer AS demand_qty
           FROM inventory_views.v_product_order_required_items r
             JOIN inventory."ProductOrder" o ON o.id = r.product_order_id
             JOIN inventory."Item" i_1 ON i_1.id = r.item_id
             LEFT JOIN inventory."StandardWeight" sw ON sw.id = i_1."standardWeightId"
          WHERE (o."productionStatus" = ANY (ARRAY['READY_TO_PRODUCE'::inventory."ProductionStatus", 'PRODUCING'::inventory."ProductionStatus", 'NEED_SUPPLIES'::inventory."ProductionStatus"])) AND (r.kind <> 'Material'::text OR r.bom_priority = 0) AND (r.kind = 'Material'::text OR r.assembly_order_id IS NULL)
          GROUP BY r.item_id
        ), family_buy_target AS (
         SELECT DISTINCT ON (i_1."itemSpecId") i_1."itemSpecId" AS spec_id,
            i_1.id AS item_id
           FROM inventory."Item" i_1
             LEFT JOIN inventory_views.v_item_spec_stock_position pos ON pos.spec_id = i_1."itemSpecId"
          WHERE i_1."itemSpecId" IS NOT NULL AND COALESCE(i_1."isUsed", false) = false AND COALESCE((i_1.properties ->> 'reorderDisabled'::text)::boolean, false) = false AND COALESCE((i_1.properties ->> 'supplierOutOfStock'::text)::boolean, false) = false
          ORDER BY i_1."itemSpecId", (
                CASE
                    WHEN pos.preferred_item_id IS NOT NULL AND i_1.id = pos.preferred_item_id THEN 0
                    ELSE 1
                END), i_1."specPriority", i_1.name, i_1.id
        ), production_demand_remapped AS (
         SELECT COALESCE(bt.item_id, pd_1.item_id) AS item_id,
            sum(pd_1.demand_qty)::integer AS demand_qty
           FROM production_demand_by_item pd_1
             JOIN inventory."Item" src ON src.id = pd_1.item_id
             LEFT JOIN family_buy_target bt ON src."itemSpecId" IS NOT NULL AND (COALESCE((src.properties ->> 'reorderDisabled'::text)::boolean, false) = true OR COALESCE(src."isUsed", false) = true) AND bt.spec_id = src."itemSpecId"
          GROUP BY (COALESCE(bt.item_id, pd_1.item_id))
        ), assembly_demand_remapped AS (
         SELECT COALESCE(bt.item_id, ad_1.item_id) AS item_id,
            sum(ad_1.demand_qty) AS demand_qty
           FROM assembly_demand_by_item ad_1
             JOIN inventory."Item" src ON src.id = ad_1.item_id
             LEFT JOIN family_buy_target bt ON src."itemSpecId" IS NOT NULL AND (COALESCE((src.properties ->> 'reorderDisabled'::text)::boolean, false) = true OR COALESCE(src."isUsed", false) = true) AND bt.spec_id = src."itemSpecId"
          GROUP BY (COALESCE(bt.item_id, ad_1.item_id))
        ), category_seasonal AS (
         SELECT COALESCE(c.name, 'Senza categoria'::text) AS category_name,
                CASE
                    WHEN min((m.date AT TIME ZONE 'Europe/Rome'::text)::date) <= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 - p.threshold_days) AND sum(
                    CASE
                        WHEN (m.date AT TIME ZONE 'Europe/Rome'::text)::date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 - p.threshold_days) AND (m.date AT TIME ZONE 'Europe/Rome'::text)::date < (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365) THEN m.quantity
                        ELSE 0
                    END) > 0 THEN LEAST(2::numeric, GREATEST(0.5, sum(
                    CASE
                        WHEN (m.date AT TIME ZONE 'Europe/Rome'::text)::date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365) AND (m.date AT TIME ZONE 'Europe/Rome'::text)::date < (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 + p.threshold_days) THEN m.quantity
                        ELSE 0
                    END)::numeric / sum(
                    CASE
                        WHEN (m.date AT TIME ZONE 'Europe/Rome'::text)::date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 - p.threshold_days) AND (m.date AT TIME ZONE 'Europe/Rome'::text)::date < (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365) THEN m.quantity
                        ELSE 0
                    END)::numeric))
                    ELSE 1::numeric
                END AS seasonal_factor
           FROM inventory."Movement" m
             JOIN inventory."Item" i_1 ON i_1.id = m."itemId"
             LEFT JOIN inventory."Category" c ON c.id = i_1."categoryId"
             CROSS JOIN params p
          WHERE (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"])) AND i_1.type <> 'TOOL'::inventory."ItemType"
          GROUP BY (COALESCE(c.name, 'Senza categoria'::text)), p.threshold_days
        ), item_category AS (
         SELECT i_1.id AS item_id,
            COALESCE(c.name, 'Senza categoria'::text) AS category_name
           FROM inventory."Item" i_1
             LEFT JOIN inventory."Category" c ON c.id = i_1."categoryId"
        ), seasonal AS (
         SELECT ic.item_id,
            COALESCE(cs.seasonal_factor, 1::numeric) AS seasonal_factor
           FROM item_category ic
             LEFT JOIN category_seasonal cs ON cs.category_name = ic.category_name
        )
 SELECT i.id AS item_id,
    COALESCE(wc.daily_consumption_weighted, 0::numeric)::numeric(14,6) AS daily_consumption_weighted,
    COALESCE(wc.daily_consumption_simple, 0::numeric)::numeric(14,6) AS daily_consumption_simple,
    COALESCE(wc.is_reliable, false) AS is_reliable,
    COALESCE(wc.movement_count, 0) AS movement_count,
    COALESCE(wc.effective_days, 0) AS effective_days,
    COALESCE(wc.total_consumption, 0::bigint) AS total_consumption,
    COALESCE(pd.demand_qty, 0) AS demand_from_production,
    COALESCE(ceil(ad.demand_qty), 0::numeric)::integer AS demand_from_assembly,
    COALESCE(se.seasonal_factor, 1::numeric)::numeric(8,4) AS seasonal_factor,
    (COALESCE(wc.daily_consumption_weighted, 0::numeric) * COALESCE(se.seasonal_factor, 1::numeric))::numeric(14,6) AS adjusted_daily_consumption
   FROM inventory."Item" i
     LEFT JOIN weighted_calc wc ON wc.item_id = i.id
     LEFT JOIN production_demand_remapped pd ON pd.item_id = i.id
     LEFT JOIN assembly_demand_remapped ad ON ad.item_id = i.id
     LEFT JOIN seasonal se ON se.item_id = i.id;

CREATE OR REPLACE VIEW inventory_views.v_item_spec_consumption_demand AS
WITH params AS (
         SELECT GREATEST(COALESCE(( SELECT
                        CASE
                            WHEN s.value IS NULL THEN 30
                            WHEN jsonb_typeof(s.value) = 'number'::text THEN s.value::text::integer
                            WHEN s.value ? 'days'::text THEN (s.value ->> 'days'::text)::integer
                            WHEN s.value::text ~ '^[0-9]+$'::text THEN s.value::text::integer
                            ELSE 30
                        END AS "case"
                   FROM inventory."Settings" s
                  WHERE s.name = 'STOCK_THRESHOLD'::inventory."SettingsName"
                 LIMIT 1), 30), 1) AS threshold_days
        ), per_spec_movements AS (
         SELECT COALESCE(m."itemSpecId", i."itemSpecId") AS spec_id,
                CASE
                    WHEN s.type = 'MATERIAL'::inventory."ItemType" AND COALESCE(pos.preferred_weight_g, 0::numeric) > 0::numeric AND (COALESCE(i.weight, sw.weight, 0::numeric) * 1000::numeric) > 0::numeric THEN m.quantity::numeric * (COALESCE(i.weight, sw.weight, 0::numeric) * 1000::numeric) / pos.preferred_weight_g
                    ELSE m.quantity::numeric
                END AS quantity,
            m.date,
            ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - (m.date AT TIME ZONE 'Europe/Rome'::text)::date AS days_ago
           FROM inventory."Movement" m
             LEFT JOIN inventory."Item" i ON i.id = m."itemId"
             LEFT JOIN inventory."StandardWeight" sw ON sw.id = i."standardWeightId"
             LEFT JOIN inventory."ItemSpec" s ON s.id = COALESCE(m."itemSpecId", i."itemSpecId")
             LEFT JOIN inventory_views.v_item_spec_stock_position pos ON pos.spec_id = s.id
             CROSS JOIN params p
          WHERE COALESCE(m."itemSpecId", i."itemSpecId") IS NOT NULL AND (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"])) AND m.date >= (CURRENT_TIMESTAMP - ((p.threshold_days::text || ' days'::text)::interval))
        ), first_use AS (
         SELECT COALESCE(m."itemSpecId", i."itemSpecId") AS spec_id,
            min((m.date AT TIME ZONE 'Europe/Rome'::text)::date) AS first_day
           FROM inventory."Movement" m
             LEFT JOIN inventory."Item" i ON i.id = m."itemId"
          WHERE COALESCE(m."itemSpecId", i."itemSpecId") IS NOT NULL AND (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"]))
          GROUP BY (COALESCE(m."itemSpecId", i."itemSpecId"))
        ), bucket_sums AS (
         SELECT pm.spec_id,
            sum(
                CASE
                    WHEN pm.days_ago >= 0 AND pm.days_ago < 7 THEN pm.quantity
                    ELSE 0::numeric
                END) AS s_recent,
            count(*)::integer AS movement_count,
            sum(pm.quantity) AS total_exact,
            ceil(sum(pm.quantity))::bigint AS total_consumption,
            ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - min((pm.date AT TIME ZONE 'Europe/Rome'::text)::date) + 1 AS oldest_age_days
           FROM per_spec_movements pm
          GROUP BY pm.spec_id
        ), weighted_raw AS (
         SELECT bs.spec_id,
            bs.movement_count,
            bs.total_consumption,
            bs.total_exact,
            bs.oldest_age_days,
            bs.s_recent,
            GREATEST(7, LEAST(p.threshold_days, ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - fu.first_day + 1)) AS obs_days,
            bs.total_consumption > 0 AND bs.oldest_age_days >= 7 AND bs.movement_count >= 3 AS is_reliable
           FROM bucket_sums bs
             CROSS JOIN params p
             JOIN first_use fu ON fu.spec_id = bs.spec_id
        ), weighted_calc AS (
         SELECT wr.spec_id,
            wr.movement_count,
            wr.total_consumption,
            wr.obs_days AS effective_days,
                CASE
                    WHEN wr.total_exact <= 0::numeric THEN 0::numeric
                    ELSE wr.total_exact / wr.obs_days::numeric
                END AS daily_consumption_simple,
            wr.is_reliable,
                CASE
                    WHEN wr.is_reliable AND wr.total_exact > 0::numeric THEN 0.75 * (wr.total_exact / wr.obs_days::numeric) + 0.25 * (wr.s_recent / LEAST(7, wr.obs_days)::numeric)
                    ELSE 0::numeric
                END AS daily_consumption_weighted
           FROM weighted_raw wr
        ), pending_assembly AS (
         SELECT ao.id,
            ao."productId" AS product_id,
            ao."skuId" AS sku_id,
            GREATEST(ao."quantityToAssemble" - ao."quantityAssembled", 0)::numeric AS remain
           FROM inventory."AssemblyOrder" ao
          WHERE (ao.status <> ALL (ARRAY['ASSEMBLY_COMPLETED'::inventory."AssemblyStatus", 'CANCELLED'::inventory."AssemblyStatus"])) AND GREATEST(ao."quantityToAssemble" - ao."quantityAssembled", 0) > 0
        ), assembly_lines AS (
         SELECT c."itemSpecId" AS spec_id,
            sum(c.quantity::numeric * pa.remain) AS qty
           FROM pending_assembly pa
             JOIN inventory."ProductToComponent" c ON c."productId" = pa.product_id AND c.priority = 0 AND (c."skuId" IS NULL OR c."skuId" = pa.sku_id)
          WHERE c."itemSpecId" IS NOT NULL
          GROUP BY c."itemSpecId"
        UNION ALL
         SELECT p."itemSpecId" AS spec_id,
            sum(p.quantity::numeric * pa.remain) AS qty
           FROM pending_assembly pa
             JOIN inventory."ProductToPackage" p ON p."productId" = pa.product_id AND p.priority = 0 AND (p."skuId" IS NULL OR p."skuId" = pa.sku_id)
          WHERE p."itemSpecId" IS NOT NULL
          GROUP BY p."itemSpecId"
        UNION ALL
         SELECT u."itemSpecId" AS spec_id,
            sum(u.quantity::numeric * pa.remain) AS qty
           FROM pending_assembly pa
             JOIN inventory."ProductToUtility" u ON u."productId" = pa.product_id AND u.priority = 0 AND (u."skuId" IS NULL OR u."skuId" = pa.sku_id)
          WHERE u."itemSpecId" IS NOT NULL
          GROUP BY u."itemSpecId"
        ), assembly_demand_by_spec AS (
         SELECT assembly_lines.spec_id,
            sum(assembly_lines.qty) AS demand_qty
           FROM assembly_lines
          GROUP BY assembly_lines.spec_id
        ), active_product_orders AS (
         SELECT o.id AS product_order_id,
            o."productId" AS product_id,
            o."skuId" AS sku_id,
            o."assemblyOrderId" AS assembly_order_id,
            o."quantityToProduce" AS quantity_to_produce,
            GREATEST(o."quantityToProduce" - o."quantityProduced", 0) AS quantity_remaining
           FROM inventory."ProductOrder" o
          WHERE o."productionStatus" = ANY (ARRAY['READY_TO_PRODUCE'::inventory."ProductionStatus", 'PRODUCING'::inventory."ProductionStatus", 'NEED_SUPPLIES'::inventory."ProductionStatus"])
        ), required_parts_remaining AS (
         SELECT popp."productOrderId" AS product_order_id,
            popp."productPartId" AS product_part_id,
            GREATEST(popp.quantity - popp."quantityProduced", 0)::numeric AS part_qty_remaining
           FROM inventory."ProductOrderProductPart" popp
             JOIN active_product_orders apo ON apo.product_order_id = popp."productOrderId"
        UNION ALL
         SELECT apo.product_order_id,
            pp.id AS product_part_id,
            (pp."quantityNeeded" * apo.quantity_remaining)::numeric AS part_qty_remaining
           FROM active_product_orders apo
             JOIN inventory."ProductPart" pp ON pp."productId" = apo.product_id
          WHERE apo.quantity_to_produce > 0 AND NOT (EXISTS ( SELECT 1
                   FROM inventory."ProductOrderProductPart" x
                  WHERE x."productOrderId" = apo.product_order_id))
        ), production_lines AS (
         SELECT c."itemSpecId" AS spec_id,
            'Component'::text AS kind,
            (c.quantity * apo.quantity_remaining)::numeric AS qty,
            0 AS bom_priority
           FROM active_product_orders apo
             JOIN inventory."ProductToComponent" c ON c."productId" = apo.product_id AND c.priority = 0 AND (c."skuId" IS NULL OR c."skuId" = apo.sku_id)
          WHERE apo.quantity_to_produce > 0 AND apo.assembly_order_id IS NULL AND c."itemSpecId" IS NOT NULL
        UNION ALL
         SELECT p."itemSpecId" AS spec_id,
            'Packaging'::text AS kind,
            (p.quantity * apo.quantity_remaining)::numeric AS qty,
            0 AS bom_priority
           FROM active_product_orders apo
             JOIN inventory."ProductToPackage" p ON p."productId" = apo.product_id AND p.priority = 0 AND (p."skuId" IS NULL OR p."skuId" = apo.sku_id)
          WHERE apo.quantity_to_produce > 0 AND apo.assembly_order_id IS NULL AND p."itemSpecId" IS NOT NULL
        UNION ALL
         SELECT u."itemSpecId" AS spec_id,
            'Utility'::text AS kind,
            (u.quantity * apo.quantity_remaining)::numeric AS qty,
            0 AS bom_priority
           FROM active_product_orders apo
             JOIN inventory."ProductToUtility" u ON u."productId" = apo.product_id AND u.priority = 0 AND (u."skuId" IS NULL OR u."skuId" = apo.sku_id)
          WHERE apo.quantity_to_produce > 0 AND apo.assembly_order_id IS NULL AND u."itemSpecId" IS NOT NULL
        UNION ALL
         SELECT mb."materialSpecId" AS spec_id,
            'Material'::text AS kind,
            mb."usedWeight" * rp.part_qty_remaining AS qty,
            mb.priority AS bom_priority
           FROM required_parts_remaining rp
             JOIN active_product_orders apo ON apo.product_order_id = rp.product_order_id
             JOIN inventory."ProductPart" pp ON pp.id = rp.product_part_id
             JOIN inventory."ProductPartMaterial" mb ON mb."productPartId" = rp.product_part_id
          WHERE pp."sourceType" = 'MAKE'::inventory."PartSourceType" AND mb."materialSpecId" IS NOT NULL
        ), production_demand AS (
         SELECT production_lines.spec_id,
            production_lines.kind,
            sum(production_lines.qty) AS total_needed
           FROM production_lines
          WHERE production_lines.kind <> 'Material'::text OR production_lines.bom_priority = 0
          GROUP BY production_lines.spec_id, production_lines.kind
        ), production_demand_by_spec AS (
         SELECT pd_1.spec_id,
            sum(
                CASE
                    WHEN pd_1.kind = 'Material'::text THEN
                    CASE
                        WHEN COALESCE(pos.preferred_weight_g, 0::numeric) > 0::numeric THEN ceil(pd_1.total_needed / pos.preferred_weight_g)
                        ELSE 0::numeric
                    END
                    ELSE pd_1.total_needed
                END)::integer AS demand_qty
           FROM production_demand pd_1
             LEFT JOIN inventory_views.v_item_spec_stock_position pos ON pos.spec_id = pd_1.spec_id
          GROUP BY pd_1.spec_id
        ), category_seasonal AS (
         SELECT COALESCE(c.name, 'Senza categoria'::text) AS category_name,
                CASE
                    WHEN min((m.date AT TIME ZONE 'Europe/Rome'::text)::date) <= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 - p.threshold_days) AND sum(
                    CASE
                        WHEN (m.date AT TIME ZONE 'Europe/Rome'::text)::date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 - p.threshold_days) AND (m.date AT TIME ZONE 'Europe/Rome'::text)::date < (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365) THEN m.quantity
                        ELSE 0
                    END) > 0 THEN LEAST(2::numeric, GREATEST(0.5, sum(
                    CASE
                        WHEN (m.date AT TIME ZONE 'Europe/Rome'::text)::date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365) AND (m.date AT TIME ZONE 'Europe/Rome'::text)::date < (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 + p.threshold_days) THEN m.quantity
                        ELSE 0
                    END)::numeric / sum(
                    CASE
                        WHEN (m.date AT TIME ZONE 'Europe/Rome'::text)::date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 - p.threshold_days) AND (m.date AT TIME ZONE 'Europe/Rome'::text)::date < (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365) THEN m.quantity
                        ELSE 0
                    END)::numeric))
                    ELSE 1::numeric
                END AS seasonal_factor
           FROM inventory."Movement" m
             JOIN inventory."Item" i ON i.id = m."itemId"
             LEFT JOIN inventory."Category" c ON c.id = i."categoryId"
             CROSS JOIN params p
          WHERE (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"])) AND i.type <> 'TOOL'::inventory."ItemType"
          GROUP BY (COALESCE(c.name, 'Senza categoria'::text)), p.threshold_days
        ), spec_category AS (
         SELECT spec_1.id AS spec_id,
            COALESCE(c.name, 'Senza categoria'::text) AS category_name
           FROM inventory."ItemSpec" spec_1
             LEFT JOIN inventory_views.v_item_spec_resolved r ON r.spec_id = spec_1.id
             LEFT JOIN inventory."Item" i ON i.id = r.item_id
             LEFT JOIN inventory."Category" c ON c.id = i."categoryId"
        ), seasonal AS (
         SELECT sc.spec_id,
            COALESCE(cs.seasonal_factor, 1::numeric) AS seasonal_factor
           FROM spec_category sc
             LEFT JOIN category_seasonal cs ON cs.category_name = sc.category_name
        )
 SELECT spec.id AS spec_id,
    COALESCE(wc.daily_consumption_weighted, 0::numeric)::numeric(14,6) AS daily_consumption_weighted,
    COALESCE(wc.daily_consumption_simple, 0::numeric)::numeric(14,6) AS daily_consumption_simple,
    COALESCE(wc.is_reliable, false) AS is_reliable,
    COALESCE(wc.movement_count, 0) AS movement_count,
    COALESCE(wc.effective_days, 0) AS effective_days,
    COALESCE(wc.total_consumption, 0::bigint) AS total_consumption,
    COALESCE(pd.demand_qty, 0) AS demand_from_production,
    COALESCE(ceil(ad.demand_qty), 0::numeric)::integer AS demand_from_assembly,
    COALESCE(se.seasonal_factor, 1::numeric)::numeric(8,4) AS seasonal_factor,
    (COALESCE(wc.daily_consumption_weighted, 0::numeric) * COALESCE(se.seasonal_factor, 1::numeric))::numeric(14,6) AS adjusted_daily_consumption
   FROM inventory."ItemSpec" spec
     LEFT JOIN weighted_calc wc ON wc.spec_id = spec.id
     LEFT JOIN production_demand_by_spec pd ON pd.spec_id = spec.id
     LEFT JOIN assembly_demand_by_spec ad ON ad.spec_id = spec.id
     LEFT JOIN seasonal se ON se.spec_id = spec.id;

CREATE OR REPLACE VIEW inventory_views.v_product_part_consumption_demand AS
WITH params AS (
         SELECT GREATEST(COALESCE(( SELECT
                        CASE
                            WHEN s.value IS NULL THEN 30
                            WHEN jsonb_typeof(s.value) = 'number'::text THEN s.value::text::integer
                            WHEN s.value ? 'days'::text THEN (s.value ->> 'days'::text)::integer
                            WHEN s.value::text ~ '^[0-9]+$'::text THEN s.value::text::integer
                            ELSE 30
                        END AS "case"
                   FROM inventory."Settings" s
                  WHERE s.name = 'STOCK_THRESHOLD'::inventory."SettingsName"
                 LIMIT 1), 30), 1) AS threshold_days
        ), buy_parts AS (
         SELECT pp.id AS product_part_id,
            pp."productId" AS product_id
           FROM inventory."ProductPart" pp
          WHERE pp."sourceType" = 'BUY'::inventory."PartSourceType"
        ), per_part_movements AS (
         SELECT m."productPartId" AS product_part_id,
            m.quantity,
            m.date,
            ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - (m.date AT TIME ZONE 'Europe/Rome'::text)::date AS days_ago
           FROM inventory."Movement" m
             JOIN buy_parts bp_1 ON bp_1.product_part_id = m."productPartId"
             CROSS JOIN params p
          WHERE m."productPartId" IS NOT NULL AND (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"])) AND m.date >= (CURRENT_TIMESTAMP - ((p.threshold_days::text || ' days'::text)::interval))
        ), first_use AS (
         SELECT m."productPartId" AS product_part_id,
            min((m.date AT TIME ZONE 'Europe/Rome'::text)::date) AS first_day
           FROM inventory."Movement" m
          WHERE m."productPartId" IS NOT NULL AND (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"]))
          GROUP BY m."productPartId"
        ), bucket_sums AS (
         SELECT pm.product_part_id,
            sum(
                CASE
                    WHEN pm.days_ago >= 0 AND pm.days_ago < 7 THEN pm.quantity
                    ELSE 0
                END)::numeric AS s_recent,
            count(*)::integer AS movement_count,
            sum(pm.quantity) AS total_consumption,
            ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - min((pm.date AT TIME ZONE 'Europe/Rome'::text)::date) + 1 AS oldest_age_days
           FROM per_part_movements pm
          GROUP BY pm.product_part_id
        ), weighted_raw AS (
         SELECT bs.product_part_id,
            bs.movement_count,
            bs.total_consumption,
            bs.oldest_age_days,
            bs.s_recent,
            GREATEST(7, LEAST(p.threshold_days, ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - fu.first_day + 1)) AS obs_days,
            bs.total_consumption > 0 AND bs.oldest_age_days >= 7 AND bs.movement_count >= 3 AS is_reliable
           FROM bucket_sums bs
             CROSS JOIN params p
             JOIN first_use fu ON fu.product_part_id = bs.product_part_id
        ), weighted_calc AS (
         SELECT wr.product_part_id,
            wr.movement_count,
            wr.total_consumption,
            wr.obs_days AS effective_days,
                CASE
                    WHEN wr.total_consumption <= 0 THEN 0::numeric
                    ELSE wr.total_consumption::numeric / wr.obs_days::numeric
                END AS daily_consumption_simple,
            wr.is_reliable,
                CASE
                    WHEN wr.is_reliable AND wr.total_consumption > 0 THEN 0.75 * (wr.total_consumption::numeric / wr.obs_days::numeric) + 0.25 * (wr.s_recent / LEAST(7, wr.obs_days)::numeric)
                    ELSE 0::numeric
                END AS daily_consumption_weighted
           FROM weighted_raw wr
        ), part_product_category AS (
         SELECT bp_1.product_part_id,
            COALESCE(c.name, 'Senza categoria'::text) AS category_name
           FROM buy_parts bp_1
             JOIN inventory."Product" pr ON pr.id = bp_1.product_id
             LEFT JOIN inventory."Item" pi ON pi.id = pr."itemId"
             LEFT JOIN inventory."Category" c ON c.id = pi."categoryId"
        ), category_seasonal AS (
         SELECT COALESCE(c.name, 'Senza categoria'::text) AS category_name,
                CASE
                    WHEN min((m.date AT TIME ZONE 'Europe/Rome'::text)::date) <= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 - p.threshold_days) AND sum(
                    CASE
                        WHEN (m.date AT TIME ZONE 'Europe/Rome'::text)::date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 - p.threshold_days) AND (m.date AT TIME ZONE 'Europe/Rome'::text)::date < (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365) THEN m.quantity
                        ELSE 0
                    END) > 0 THEN LEAST(2::numeric, GREATEST(0.5, sum(
                    CASE
                        WHEN (m.date AT TIME ZONE 'Europe/Rome'::text)::date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365) AND (m.date AT TIME ZONE 'Europe/Rome'::text)::date < (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 + p.threshold_days) THEN m.quantity
                        ELSE 0
                    END)::numeric / sum(
                    CASE
                        WHEN (m.date AT TIME ZONE 'Europe/Rome'::text)::date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365 - p.threshold_days) AND (m.date AT TIME ZONE 'Europe/Rome'::text)::date < (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date) - 365) THEN m.quantity
                        ELSE 0
                    END)::numeric))
                    ELSE 1::numeric
                END AS seasonal_factor
           FROM inventory."Movement" m
             JOIN inventory."Item" i ON i.id = m."itemId"
             LEFT JOIN inventory."Category" c ON c.id = i."categoryId"
             CROSS JOIN params p
          WHERE (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"])) AND i.type <> 'TOOL'::inventory."ItemType"
          GROUP BY (COALESCE(c.name, 'Senza categoria'::text)), p.threshold_days
        ), seasonal AS (
         SELECT ppc.product_part_id,
            COALESCE(cs.seasonal_factor, 1::numeric) AS seasonal_factor
           FROM part_product_category ppc
             LEFT JOIN category_seasonal cs ON cs.category_name = ppc.category_name
        )
 SELECT bp.product_part_id,
    COALESCE(wc.daily_consumption_weighted, 0::numeric)::numeric(14,6) AS daily_consumption_weighted,
    COALESCE(wc.daily_consumption_simple, 0::numeric)::numeric(14,6) AS daily_consumption_simple,
    COALESCE(wc.is_reliable, false) AS is_reliable,
    COALESCE(wc.movement_count, 0) AS movement_count,
    COALESCE(wc.effective_days, 0) AS effective_days,
    COALESCE(wc.total_consumption, 0::bigint) AS total_consumption,
    COALESCE(rps.reserved_quantity, 0) AS demand_from_production,
    0 AS demand_from_assembly,
    COALESCE(se.seasonal_factor, 1::numeric)::numeric(8,4) AS seasonal_factor,
    (COALESCE(wc.daily_consumption_weighted, 0::numeric) * COALESCE(se.seasonal_factor, 1::numeric))::numeric(14,6) AS adjusted_daily_consumption
   FROM buy_parts bp
     LEFT JOIN weighted_calc wc ON wc.product_part_id = bp.product_part_id
     LEFT JOIN inventory_views.v_product_part_reserved_stock rps ON rps.product_part_id = bp.product_part_id
     LEFT JOIN seasonal se ON se.product_part_id = bp.product_part_id;

CREATE OR REPLACE VIEW inventory_views.v_product_labor_time_stats AS
WITH raw_ops AS (
         SELECT v_assembly_labor_samples.product_id,
            v_assembly_labor_samples.assembly_order_id,
            max(v_assembly_labor_samples.seconds_per_unit) AS seconds_per_unit,
            max(v_assembly_labor_samples.labor_cost_per_unit) AS labor_cost_per_unit,
            max(v_assembly_labor_samples.quantity_produced) AS quantity_produced,
            max(v_assembly_labor_samples."endedAt") AS "endedAt"
           FROM inventory_views.v_assembly_labor_samples
          GROUP BY v_assembly_labor_samples.product_id, v_assembly_labor_samples.assembly_order_id
        ), bounded_ops AS (
         SELECT raw_ops.product_id,
            raw_ops.assembly_order_id,
            raw_ops.seconds_per_unit,
            raw_ops.labor_cost_per_unit,
            raw_ops.quantity_produced,
            raw_ops."endedAt"
           FROM raw_ops
          WHERE raw_ops.seconds_per_unit >= 10::numeric AND raw_ops.seconds_per_unit <= 21600::numeric
        ), iqr_stats AS (
         SELECT bounded_ops.product_id,
            percentile_cont(0.25::double precision) WITHIN GROUP (ORDER BY (bounded_ops.seconds_per_unit::double precision)) AS q1,
            percentile_cont(0.75::double precision) WITHIN GROUP (ORDER BY (bounded_ops.seconds_per_unit::double precision)) AS q3
           FROM bounded_ops
          GROUP BY bounded_ops.product_id
        ), clean_ops AS (
         SELECT r.product_id,
            r.assembly_order_id,
            r.seconds_per_unit,
            r.labor_cost_per_unit,
            r.quantity_produced,
            r."endedAt"
           FROM bounded_ops r
             JOIN iqr_stats s ON r.product_id = s.product_id
             CROSS JOIN LATERAL ( SELECT GREATEST(s.q3 - s.q1, 0::numeric::double precision) AS iqr) iq
          WHERE iq.iqr > 0::double precision AND r.seconds_per_unit::double precision >= (s.q1 - 1.5::double precision * iq.iqr) AND r.seconds_per_unit::double precision <= (s.q3 + 1.5::double precision * iq.iqr) OR iq.iqr = 0::double precision
        ), winsor_bounds AS (
         SELECT clean_ops.product_id,
            percentile_cont(0.05::double precision) WITHIN GROUP (ORDER BY (clean_ops.seconds_per_unit::double precision)) AS p05,
            percentile_cont(0.95::double precision) WITHIN GROUP (ORDER BY (clean_ops.seconds_per_unit::double precision)) AS p95
           FROM clean_ops
          GROUP BY clean_ops.product_id
        ), robust_ops AS (
         SELECT c.product_id,
            c.assembly_order_id,
            LEAST(GREATEST(c.seconds_per_unit::double precision, w.p05), w.p95) AS seconds_per_unit,
            c.labor_cost_per_unit,
            c.quantity_produced,
            c."endedAt"
           FROM clean_ops c
             JOIN winsor_bounds w ON w.product_id = c.product_id
        ), product_totals AS (
         SELECT robust_ops.product_id,
            avg(robust_ops.seconds_per_unit)::numeric AS avg_seconds_per_unit_total,
            percentile_cont(0.5::double precision) WITHIN GROUP (ORDER BY robust_ops.seconds_per_unit) AS median_seconds_per_unit,
            avg(robust_ops.labor_cost_per_unit) AS avg_labor_cost_per_unit_total,
            percentile_cont(0.5::double precision) WITHIN GROUP (ORDER BY (robust_ops.labor_cost_per_unit::double precision)) AS median_labor_cost_per_unit
           FROM robust_ops
          GROUP BY robust_ops.product_id
        ), monthly_detail AS (
         SELECT robust_ops.product_id,
            date_trunc('month'::text, robust_ops."endedAt", 'Europe/Rome'::text) AS op_month,
            avg(robust_ops.seconds_per_unit) AS month_avg_spu,
            avg(robust_ops.labor_cost_per_unit) AS month_avg_labor_cost
           FROM robust_ops
          GROUP BY robust_ops.product_id, (date_trunc('month'::text, robust_ops."endedAt", 'Europe/Rome'::text))
        ), monthly_totals AS (
         SELECT monthly_detail.product_id,
            avg(monthly_detail.month_avg_spu)::numeric AS avg_seconds_per_unit_monthly,
            avg(monthly_detail.month_avg_labor_cost) AS avg_labor_cost_per_unit_monthly,
            count(*)::integer AS months_with_data
           FROM monthly_detail
          GROUP BY monthly_detail.product_id
        ), sample_counts AS (
         SELECT robust_ops.product_id,
            count(*)::integer AS sample_size_total
           FROM robust_ops
          GROUP BY robust_ops.product_id
        ), recent_raw AS (
         SELECT bounded_ops.product_id,
            bounded_ops.assembly_order_id,
            bounded_ops.seconds_per_unit,
            bounded_ops.labor_cost_per_unit,
            bounded_ops.quantity_produced,
            bounded_ops."endedAt"
           FROM bounded_ops
          WHERE bounded_ops."endedAt" >= (now() - '90 days'::interval)
        ), recent_iqr_stats AS (
         SELECT recent_raw.product_id,
            percentile_cont(0.25::double precision) WITHIN GROUP (ORDER BY (recent_raw.seconds_per_unit::double precision)) AS q1,
            percentile_cont(0.75::double precision) WITHIN GROUP (ORDER BY (recent_raw.seconds_per_unit::double precision)) AS q3
           FROM recent_raw
          GROUP BY recent_raw.product_id
        ), recent_clean_ops AS (
         SELECT r.product_id,
            r.assembly_order_id,
            r.seconds_per_unit,
            r.labor_cost_per_unit,
            r.quantity_produced,
            r."endedAt"
           FROM recent_raw r
             JOIN recent_iqr_stats s ON r.product_id = s.product_id
             CROSS JOIN LATERAL ( SELECT GREATEST(s.q3 - s.q1, 0::numeric::double precision) AS iqr) iq
          WHERE iq.iqr > 0::double precision AND r.seconds_per_unit::double precision >= (s.q1 - 1.5::double precision * iq.iqr) AND r.seconds_per_unit::double precision <= (s.q3 + 1.5::double precision * iq.iqr) OR iq.iqr = 0::double precision
        ), recent_winsor_bounds AS (
         SELECT recent_clean_ops.product_id,
            percentile_cont(0.05::double precision) WITHIN GROUP (ORDER BY (recent_clean_ops.seconds_per_unit::double precision)) AS p05,
            percentile_cont(0.95::double precision) WITHIN GROUP (ORDER BY (recent_clean_ops.seconds_per_unit::double precision)) AS p95
           FROM recent_clean_ops
          GROUP BY recent_clean_ops.product_id
        ), recent_robust_ops AS (
         SELECT c.product_id,
            LEAST(GREATEST(c.seconds_per_unit::double precision, w.p05), w.p95) AS seconds_per_unit,
            c.labor_cost_per_unit,
            c."endedAt"
           FROM recent_clean_ops c
             JOIN recent_winsor_bounds w ON w.product_id = c.product_id
        ), recent_product_totals AS (
         SELECT recent_robust_ops.product_id,
            avg(recent_robust_ops.seconds_per_unit)::numeric AS recent_avg_seconds_per_unit,
            percentile_cont(0.5::double precision) WITHIN GROUP (ORDER BY recent_robust_ops.seconds_per_unit) AS recent_median_seconds_per_unit,
            avg(recent_robust_ops.labor_cost_per_unit) AS recent_avg_labor_cost_per_unit,
            percentile_cont(0.5::double precision) WITHIN GROUP (ORDER BY (recent_robust_ops.labor_cost_per_unit::double precision)) AS recent_median_labor_cost_per_unit
           FROM recent_robust_ops
          GROUP BY recent_robust_ops.product_id
        ), recent_sample_counts AS (
         SELECT recent_robust_ops.product_id,
            count(*)::integer AS recent_sample_size
           FROM recent_robust_ops
          GROUP BY recent_robust_ops.product_id
        )
 SELECT pt.product_id,
    pt.median_seconds_per_unit::numeric(12,2) AS median_seconds_per_unit,
    pt.avg_seconds_per_unit_total::numeric(12,2) AS avg_seconds_per_unit_total,
    COALESCE(mt.avg_seconds_per_unit_monthly, pt.avg_seconds_per_unit_total)::numeric(12,2) AS avg_seconds_per_unit_monthly,
    (pt.median_seconds_per_unit / 60.0::double precision)::numeric(10,2) AS median_minutes_per_unit,
    (pt.avg_seconds_per_unit_total / 60.0)::numeric(10,2) AS avg_minutes_per_unit_total,
    (COALESCE(mt.avg_seconds_per_unit_monthly, pt.avg_seconds_per_unit_total) / 60.0)::numeric(10,2) AS avg_minutes_per_unit_monthly,
    COALESCE(sc.sample_size_total, 0) AS sample_size_total,
    COALESCE(mt.months_with_data, 0) AS months_with_data,
        CASE
            WHEN COALESCE(rsc.recent_sample_size, 0) >= 3 THEN rpt.recent_median_seconds_per_unit::numeric(12,2)
            ELSE NULL::numeric
        END AS recent_median_seconds_per_unit,
        CASE
            WHEN COALESCE(rsc.recent_sample_size, 0) >= 3 THEN rpt.recent_avg_seconds_per_unit::numeric(12,2)
            ELSE NULL::numeric
        END AS recent_avg_seconds_per_unit,
        CASE
            WHEN COALESCE(rsc.recent_sample_size, 0) >= 3 THEN (rpt.recent_median_seconds_per_unit / 60.0::double precision)::numeric(10,2)
            ELSE NULL::numeric
        END AS recent_median_minutes_per_unit,
        CASE
            WHEN COALESCE(rsc.recent_sample_size, 0) >= 3 THEN (rpt.recent_avg_seconds_per_unit / 60.0)::numeric(10,2)
            ELSE NULL::numeric
        END AS recent_avg_minutes_per_unit,
    COALESCE(rsc.recent_sample_size, 0) AS recent_sample_size,
    pt.median_labor_cost_per_unit::numeric(12,4) AS median_labor_cost_per_unit,
    pt.avg_labor_cost_per_unit_total::numeric(12,4) AS avg_labor_cost_per_unit_total,
    COALESCE(mt.avg_labor_cost_per_unit_monthly, pt.avg_labor_cost_per_unit_total)::numeric(12,4) AS avg_labor_cost_per_unit_monthly,
        CASE
            WHEN COALESCE(rsc.recent_sample_size, 0) >= 3 THEN rpt.recent_median_labor_cost_per_unit::numeric(12,4)
            ELSE NULL::numeric
        END AS recent_median_labor_cost_per_unit,
        CASE
            WHEN COALESCE(rsc.recent_sample_size, 0) >= 3 THEN rpt.recent_avg_labor_cost_per_unit::numeric(12,4)
            ELSE NULL::numeric
        END AS recent_avg_labor_cost_per_unit
   FROM product_totals pt
     LEFT JOIN monthly_totals mt ON mt.product_id = pt.product_id
     LEFT JOIN sample_counts sc ON sc.product_id = pt.product_id
     LEFT JOIN recent_product_totals rpt ON rpt.product_id = pt.product_id
     LEFT JOIN recent_sample_counts rsc ON rsc.product_id = pt.product_id;
