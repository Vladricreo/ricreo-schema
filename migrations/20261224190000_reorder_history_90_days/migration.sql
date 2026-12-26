-- Riordino fornitori: lo storico dei consumi passa da 30 a 90 giorni, la copertura resta quella impostata
-- [utente 24/12: «allargherei il periodo di 90 giorni di utilizzo piuttosto che 30»] (R-522, S-502).
--   Prima la finestra dello storico era STOCK_THRESHOLD.days, cioè gli stessi giorni di copertura: alzarla
--   avrebbe alzato anche gli ordini. Ora è una costante nelle viste (`history_days`); l'impostazione decide solo
--   la copertura, nel codice di Inventory.
--   v_item_consumption_demand, v_item_spec_consumption_demand: 90 giorni. Resta il peso 75% finestra / 25% ultimi 7.
--   v_product_part_consumption_demand: 30 giorni. Le parti BUY si consumano a lotti interi in un giorno: con 90 un
--     solo assemblaggio sembrerebbe consumo. Le guida la previsione dalle vendite (R-191).
-- Stagionalità neutra (`seasonal_factor` = 1): il confronto con l'anno prima sarebbe partito a fine gennaio 2027 su
-- dati di gennaio 2026 quasi vuoti, e su un anno solo salta fra 0,5 e 2 da un mese all'altro. Si riaccende solo con
-- una decisione (S-257).
-- Corpo preso dalla definizione in produzione del 24/12 (pg_get_viewdef). Stesse colonne e stessi tipi: CREATE OR
-- REPLACE tiene i permessi. Sorgente leggibile in Ricreo-Inventory/client/prisma/custom_migrations/sql/
-- consumption_demand_views.sql.

CREATE OR REPLACE VIEW inventory_views.v_item_consumption_demand AS
WITH params AS (
         SELECT 90 AS history_days
        ), per_item_movements AS (
         SELECT m."itemId" AS item_id,
            m.quantity,
            m.date,
            (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - (m.date AT TIME ZONE 'Europe/Rome'::text)::date AS days_ago
           FROM inventory."Movement" m
             CROSS JOIN params p
          WHERE m."itemId" IS NOT NULL AND (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"])) AND m.date >= (CURRENT_TIMESTAMP - ((p.history_days::text || ' days'::text)::interval))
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
            (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - min((pm.date AT TIME ZONE 'Europe/Rome'::text)::date) + 1 AS oldest_age_days
           FROM per_item_movements pm
          GROUP BY pm.item_id
        ), weighted_raw AS (
         SELECT bs.item_id,
            bs.movement_count,
            bs.total_consumption,
            bs.oldest_age_days,
            bs.s_recent,
            GREATEST(7, LEAST(p.history_days, (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - fu.first_day + 1)) AS obs_days,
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
    1::numeric(8,4) AS seasonal_factor,
    COALESCE(wc.daily_consumption_weighted, 0::numeric)::numeric(14,6) AS adjusted_daily_consumption
   FROM inventory."Item" i
     LEFT JOIN weighted_calc wc ON wc.item_id = i.id
     LEFT JOIN production_demand_remapped pd ON pd.item_id = i.id
     LEFT JOIN assembly_demand_remapped ad ON ad.item_id = i.id;

CREATE OR REPLACE VIEW inventory_views.v_item_spec_consumption_demand AS
WITH params AS (
         SELECT 90 AS history_days
        ), per_spec_movements AS (
         SELECT COALESCE(m."itemSpecId", i."itemSpecId") AS spec_id,
                CASE
                    WHEN s.type = 'MATERIAL'::inventory."ItemType" AND COALESCE(pos.preferred_weight_g, 0::numeric) > 0::numeric AND (COALESCE(i.weight, sw.weight, 0::numeric) * 1000::numeric) > 0::numeric THEN m.quantity::numeric * (COALESCE(i.weight, sw.weight, 0::numeric) * 1000::numeric) / pos.preferred_weight_g
                    ELSE m.quantity::numeric
                END AS quantity,
            m.date,
            (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - (m.date AT TIME ZONE 'Europe/Rome'::text)::date AS days_ago
           FROM inventory."Movement" m
             LEFT JOIN inventory."Item" i ON i.id = m."itemId"
             LEFT JOIN inventory."StandardWeight" sw ON sw.id = i."standardWeightId"
             LEFT JOIN inventory."ItemSpec" s ON s.id = COALESCE(m."itemSpecId", i."itemSpecId")
             LEFT JOIN inventory_views.v_item_spec_stock_position pos ON pos.spec_id = s.id
             CROSS JOIN params p
          WHERE COALESCE(m."itemSpecId", i."itemSpecId") IS NOT NULL AND (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"])) AND m.date >= (CURRENT_TIMESTAMP - ((p.history_days::text || ' days'::text)::interval))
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
            (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - min((pm.date AT TIME ZONE 'Europe/Rome'::text)::date) + 1 AS oldest_age_days
           FROM per_spec_movements pm
          GROUP BY pm.spec_id
        ), weighted_raw AS (
         SELECT bs.spec_id,
            bs.movement_count,
            bs.total_consumption,
            bs.total_exact,
            bs.oldest_age_days,
            bs.s_recent,
            GREATEST(7, LEAST(p.history_days, (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - fu.first_day + 1)) AS obs_days,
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
    1::numeric(8,4) AS seasonal_factor,
    COALESCE(wc.daily_consumption_weighted, 0::numeric)::numeric(14,6) AS adjusted_daily_consumption
   FROM inventory."ItemSpec" spec
     LEFT JOIN weighted_calc wc ON wc.spec_id = spec.id
     LEFT JOIN production_demand_by_spec pd ON pd.spec_id = spec.id
     LEFT JOIN assembly_demand_by_spec ad ON ad.spec_id = spec.id;

CREATE OR REPLACE VIEW inventory_views.v_product_part_consumption_demand AS
WITH params AS (
         SELECT 30 AS history_days
        ), buy_parts AS (
         SELECT pp.id AS product_part_id,
            pp."productId" AS product_id
           FROM inventory."ProductPart" pp
          WHERE pp."sourceType" = 'BUY'::inventory."PartSourceType"
        ), per_part_movements AS (
         SELECT m."productPartId" AS product_part_id,
            m.quantity,
            m.date,
            (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - (m.date AT TIME ZONE 'Europe/Rome'::text)::date AS days_ago
           FROM inventory."Movement" m
             JOIN buy_parts bp_1 ON bp_1.product_part_id = m."productPartId"
             CROSS JOIN params p
          WHERE m."productPartId" IS NOT NULL AND (m.type = ANY (ARRAY['USO'::inventory."MovementType", 'VENDITA'::inventory."MovementType", 'TRASH'::inventory."MovementType"])) AND m.date >= (CURRENT_TIMESTAMP - ((p.history_days::text || ' days'::text)::interval))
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
            (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - min((pm.date AT TIME ZONE 'Europe/Rome'::text)::date) + 1 AS oldest_age_days
           FROM per_part_movements pm
          GROUP BY pm.product_part_id
        ), weighted_raw AS (
         SELECT bs.product_part_id,
            bs.movement_count,
            bs.total_consumption,
            bs.oldest_age_days,
            bs.s_recent,
            GREATEST(7, LEAST(p.history_days, (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Rome'::text)::date - fu.first_day + 1)) AS obs_days,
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
    1::numeric(8,4) AS seasonal_factor,
    COALESCE(wc.daily_consumption_weighted, 0::numeric)::numeric(14,6) AS adjusted_daily_consumption
   FROM buy_parts bp
     LEFT JOIN weighted_calc wc ON wc.product_part_id = bp.product_part_id
     LEFT JOIN inventory_views.v_product_part_reserved_stock rps ON rps.product_part_id = bp.product_part_id;
