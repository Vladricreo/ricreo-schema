-- v_fba_inventory: i pezzi spediti ad Amazon contano una volta sola.
-- Prima: stock_days e restock_action usavano quantity_total + in_transit_qty (spedito degli ultimi 2 giorni).
-- Appena Amazon registra la spedizione gli stessi pezzi sono anche in quantity_inbound, che è dentro
-- quantity_total: fino a 2 giorni di doppio conteggio (22/12: B0F1DRQHMS a 115 giorni invece di 59).
-- Ora si aggiunge solo lo spedito recente che Amazon non mostra ancora (unseen_fba_shipments):
--   spedito recente − già ricevuto − (inbound Amazon − pezzi ancora in viaggio delle spedizioni più vecchie)
-- La parte sulle spedizioni più vecchie serve quando due spedizioni dello stesso SKU viaggiano insieme:
-- l'inbound della prima non deve nascondere la seconda, appena partita.
-- Senza righe di ricevuto (FbaShipmentReceiptItem) vale spedito recente − inbound.
-- in_transit_qty resta lo spedito degli ultimi 2 giorni (la legge Product Console).
-- Corpo preso dalla definizione in produzione del 22/12 (pg_get_viewdef). Stesse colonne e stessi tipi:
-- CREATE OR REPLACE tiene i permessi. Sorgente leggibile in Ricreo-Inventory/client/prisma/custom_migrations/
-- sql/fba_inventory_view.sql. Test: Ricreo-Inventory/client/src/lib/fba/fba-inventory-view.test.ts.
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
           FROM generate_series((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - '29 days'::interval, (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date::timestamp without time zone, '1 day'::interval) d_1(d)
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
          WHERE asd.date >= ((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - '90 days'::interval)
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
          WHERE m.type = 'VENDITA'::inventory."MovementType" AND m.date >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - 2)::timestamp without time zone AT TIME ZONE 'Europe/Rome'::text)
          GROUP BY ap_1.id
        ), open_fba_shipments AS (
         SELECT s.id,
            s."planId" AS plan_id
           FROM inventory."FbaShipment" s
          WHERE s.status::text = ANY (ARRAY['SHIPPED'::text, 'IN_TRANSIT'::text, 'DELIVERED'::text, 'CHECKED_IN'::text, 'RECEIVING'::text])
        ), open_fba_receipts AS (
         SELECT ap_1.id AS ap_id,
            sum(GREATEST(r."quantityShipped" - r."quantityReceived", 0)) FILTER (WHERE NOT sent.is_recent) AS older_pending_qty,
            sum(r."quantityReceived") FILTER (WHERE sent.is_recent) AS recent_received_qty
           FROM ( SELECT m."skuId",
                    m."fbaShipmentPlanId" AS plan_id,
                    min(m.date) >= (((CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - 2)::timestamp without time zone AT TIME ZONE 'Europe/Rome'::text) AS is_recent
                   FROM inventory."Movement" m
                  WHERE m.type = 'VENDITA'::inventory."MovementType" AND (m."fbaShipmentPlanId" IN ( SELECT open_fba_shipments.plan_id
                           FROM open_fba_shipments))
                  GROUP BY m."skuId", m."fbaShipmentPlanId") sent
             JOIN inventory."AmazonProduct" ap_1 ON ap_1."skuId" = sent."skuId"
             JOIN inventory."Sku" k ON k.id = sent."skuId"
             JOIN open_fba_shipments os ON os.plan_id = sent.plan_id
             JOIN inventory."FbaShipmentReceiptItem" r ON r."shipmentId" = os.id AND btrim(r.msku) = btrim(COALESCE(NULLIF(btrim(k."amazonInboundMsku"), ''::text), k.code))
          GROUP BY ap_1.id
        ), unseen_fba_shipments AS (
         SELECT pfs_1.ap_id,
            GREATEST(pfs_1.in_transit_qty - COALESCE(ofr.recent_received_qty, 0::bigint) - GREATEST(ap_1."quantityInbound" - COALESCE(ofr.older_pending_qty, 0::bigint), 0::bigint), 0::bigint)::integer AS unseen_qty
           FROM pending_fba_shipments pfs_1
             JOIN inventory."AmazonProduct" ap_1 ON ap_1.id = pfs_1.ap_id
             LEFT JOIN open_fba_receipts ofr ON ofr.ap_id = pfs_1.ap_id
        ), demand AS (
         SELECT ap_1.id AS ap_id,
                CASE
                    WHEN (ap_1."quantityTotal" + COALESCE(ufs_1.unseen_qty, 0)) <= 0 THEN GREATEST(COALESCE(v_1.sales_velocity, 0::double precision), COALESCE(h.historical_velocity, 0::numeric)::double precision)
                    ELSE COALESCE(v_1.sales_velocity, 0::double precision)
                END AS demand_velocity
           FROM inventory."AmazonProduct" ap_1
             LEFT JOIN velocity v_1 ON v_1.ap_id = ap_1.id
             LEFT JOIN historical h ON h.ap_id = ap_1.id
             LEFT JOIN unseen_fba_shipments ufs_1 ON ufs_1.ap_id = ap_1.id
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
            WHEN COALESCE(d.demand_velocity, 0::double precision) > 0::double precision THEN floor((ap."quantityTotal" + COALESCE(ufs.unseen_qty, 0))::numeric::double precision / d.demand_velocity)::integer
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
            WHEN floor((ap."quantityTotal" + COALESCE(ufs.unseen_qty, 0))::numeric::double precision / d.demand_velocity) <= (par.restock_time + saf.safety_stock_days)::double precision THEN 'NOW'::text
            WHEN floor((ap."quantityTotal" + COALESCE(ufs.unseen_qty, 0))::numeric::double precision / d.demand_velocity) <= (par.restock_time::numeric * 1.5 + saf.safety_stock_days::numeric)::double precision THEN 'SOON'::text
            WHEN floor((ap."quantityTotal" + COALESCE(ufs.unseen_qty, 0))::numeric::double precision / d.demand_velocity) > ((par.optimal_stock_days + saf.safety_stock_days)::numeric * 1.2)::double precision THEN 'OVERSTOCK'::text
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
     LEFT JOIN unseen_fba_shipments ufs ON ufs.ap_id = ap.id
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