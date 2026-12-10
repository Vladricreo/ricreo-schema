-- Print Farm (10/12): tempo di swap/runout e scarico dagli accessi.
-- Una riga per unità di lavoro: swap/runout concluso (FilamentSwapSession) o
-- gruppo di scarico (PrinterHarvest della stessa persona e stampante a ≤ 60 s
-- dalla precedente). L'unità si abbina alla permanenza su pagina della stessa
-- persona (AppPageVisit) che la contiene; la durata della permanenza si divide
-- in parti uguali tra le sue unità. Unica implementazione della divisione:
-- la leggono il Print Farm (Prisma, VPfAccessWorkUnit) e Finance.
--
-- Nessuna finestra di date: filtra chi legge, su "unitDate". Il filtro non
-- scende sotto i window (conteggio per permanenza): la vista si calcola tutta
-- e poi si filtra.
--
-- Colonne:
--   kind      trigger della sessione (SWAP/RUNOUT/MISMATCH/MANUAL) o HARVEST
--   unitId    id della sessione, o della prima PrinterHarvest del gruppo
--   unitDate  finishedAt della sessione, o prima harvestedAt del gruppo
--   at        istante dell'unità usato per l'abbinamento (null = nessun evento)
--   deviceId  dispositivo dell'evento, se noto
--   visitId   permanenza abbinata (null = non misurata, anche se la
--             permanenza dura meno di 15 s)
--   seconds   secondi attribuiti all'unità (null = non misurata)
--
-- Solo vista nuova: nessun effetto sulle altre app.

CREATE SCHEMA IF NOT EXISTS "print_farm_views";

CREATE OR REPLACE VIEW "print_farm_views"."v_pf_access_work_unit"
WITH (security_invoker = true) AS
WITH swap_units AS (
  -- Swap/runout conclusi e non abbandonati. Eventi swap.mount/swap.conclude
  -- della stessa persona sulla stessa stampante tra startedAt e finishedAt
  -- + 10 min (lo SWAP si chiude allo step «sostituisci», «concludi» arriva
  -- dopo). at = evento più recente; deviceId = evento più recente con
  -- dispositivo noto.
  SELECT
    s."trigger"::TEXT AS "kind",
    s."id"::TEXT AS "unitId",
    s."operatorUserId" AS "userId",
    s."printerId",
    s."finishedAt" AS "unitDate",
    dev."deviceId",
    ev."createdAt" AS "at",
    ev."createdAt" AS "endAt"
  FROM "print-farm"."FilamentSwapSession" s
  LEFT JOIN LATERAL (
    SELECT e."createdAt"
    FROM "inventory"."ActivityEvent" e
    WHERE e."actorUserId" = s."operatorUserId"
      AND e."app" = 'print-farm'
      AND e."action" IN ('swap.mount', 'swap.conclude')
      AND e."printerId" = s."printerId"
      AND e."createdAt" BETWEEN s."startedAt" AND s."finishedAt" + INTERVAL '10 minutes'
    ORDER BY e."createdAt" DESC, e."id"
    LIMIT 1
  ) ev ON TRUE
  LEFT JOIN LATERAL (
    SELECT e."deviceId"
    FROM "inventory"."ActivityEvent" e
    WHERE e."actorUserId" = s."operatorUserId"
      AND e."app" = 'print-farm'
      AND e."action" IN ('swap.mount', 'swap.conclude')
      AND e."printerId" = s."printerId"
      AND e."createdAt" BETWEEN s."startedAt" AND s."finishedAt" + INTERVAL '10 minutes'
      AND e."deviceId" IS NOT NULL
    ORDER BY e."createdAt" DESC, e."id"
    LIMIT 1
  ) dev ON TRUE
  WHERE s."finishedAt" IS NOT NULL
    AND NOT s."abandoned"
),
harvest_marked AS (
  -- Inizio di un gruppo: prima riga, o più di 60 s dalla precedente
  -- (stessa persona e stampante).
  SELECT
    h."id",
    h."harvestedByUserId" AS "userId",
    h."printerId",
    h."harvestedAt",
    CASE
      WHEN LAG(h."harvestedAt") OVER w IS NULL
        OR h."harvestedAt" - LAG(h."harvestedAt") OVER w > INTERVAL '60 seconds'
      THEN 1 ELSE 0
    END AS "isStart"
  FROM "print-farm"."PrinterHarvest" h
  WINDOW w AS (PARTITION BY h."harvestedByUserId", h."printerId" ORDER BY h."harvestedAt", h."id")
),
harvest_grouped AS (
  SELECT
    m.*,
    SUM(m."isStart") OVER (
      PARTITION BY m."userId", m."printerId" ORDER BY m."harvestedAt", m."id"
    ) AS "grp"
  FROM harvest_marked m
),
harvest_groups AS (
  -- Un gruppo: id e ora della prima riga, ora dell'ultima.
  SELECT
    (ARRAY_AGG(g."id" ORDER BY g."harvestedAt", g."id"))[1] AS "id",
    g."userId",
    g."printerId",
    MIN(g."harvestedAt") AS "firstAt",
    MAX(g."harvestedAt") AS "lastAt"
  FROM harvest_grouped g
  GROUP BY g."userId", g."printerId", g."grp"
),
harvest_units AS (
  -- Gruppo di scarico; deviceId dall'evento HARVEST della stessa persona (e
  -- stampante, se l'evento la porta) più vicino alla prima riga, entro 30 s,
  -- solo eventi con dispositivo noto. at = prima riga (abbinamento); endAt =
  -- ultima riga (allunga la permanenza).
  SELECT
    'HARVEST'::TEXT AS "kind",
    f."id"::TEXT AS "unitId",
    f."userId",
    f."printerId",
    f."firstAt" AS "unitDate",
    ev."deviceId",
    f."firstAt" AS "at",
    f."lastAt" AS "endAt"
  FROM harvest_groups f
  LEFT JOIN LATERAL (
    SELECT e."deviceId"
    FROM "inventory"."ActivityEvent" e
    WHERE e."actorUserId" = f."userId"
      AND e."app" = 'print-farm'
      AND e."area" = 'HARVEST'
      AND (e."printerId" IS NULL OR e."printerId" = f."printerId")
      AND e."deviceId" IS NOT NULL
      AND e."createdAt" BETWEEN f."firstAt" - INTERVAL '30 seconds'
                            AND f."firstAt" + INTERVAL '30 seconds'
    ORDER BY ABS(EXTRACT(EPOCH FROM (e."createdAt" - f."firstAt"))), e."id"
    LIMIT 1
  ) ev ON TRUE
),
units AS (
  SELECT * FROM swap_units
  UNION ALL
  SELECT * FROM harvest_units
),
matched AS (
  -- Permanenza della stessa persona che contiene l'unità (fino a 60 s dopo
  -- l'ultimo battito), sullo stesso dispositivo se noto; la più recente.
  -- Limite inferiore di 12 h sull'inizio: il costo non cresce con lo storico.
  SELECT
    u.*,
    v."id" AS "visitId",
    v."startedAt" AS "visitStartedAt",
    v."lastSeenAt" AS "visitLastSeenAt"
  FROM units u
  LEFT JOIN LATERAL (
    SELECT pv."id", pv."startedAt", pv."lastSeenAt"
    FROM "inventory"."AppPageVisit" pv
    WHERE u."at" IS NOT NULL
      AND pv."userId" = u."userId"
      AND pv."app" = 'print-farm'
      AND pv."startedAt" <= u."at"
      AND pv."startedAt" >= u."at" - INTERVAL '12 hours'
      AND u."at" <= pv."lastSeenAt" + INTERVAL '60 seconds'
      AND (u."deviceId" IS NULL OR pv."deviceId" = u."deviceId")
    ORDER BY pv."lastSeenAt" DESC, pv."id"
    LIMIT 1
  ) v ON TRUE
)
SELECT
  d."kind",
  d."unitId",
  d."userId",
  d."printerId",
  d."unitDate",
  d."deviceId",
  d."at",
  d."visitId",
  -- Permanenza sotto i 15 s: non misurata (dopo uno standby il tocco di conferma
  -- apre una permanenza di pochi secondi che conterebbe ~0 s per uno swap lungo).
  CASE WHEN d."visitId" IS NULL OR d."visitSeconds" < 15 THEN NULL
    ELSE d."visitSeconds" / d."visitUnits"
  END::NUMERIC AS "seconds"
FROM (
  SELECT
    m.*,
    EXTRACT(EPOCH FROM (
      GREATEST(m."visitLastSeenAt", MAX(m."endAt") OVER (PARTITION BY m."visitId"))
      - m."visitStartedAt"
    )) AS "visitSeconds",
    COUNT(*) OVER (PARTITION BY m."visitId") AS "visitUnits"
  FROM matched m
) d;

-- Stessi permessi delle altre viste di print_farm_views (nessun GRANT): la
-- leggono il proprietario (app Print Farm) e le funzioni security definer di
-- Finance. security_invoker: chi legge deve poter leggere le tabelle sotto.
REVOKE ALL ON "print_farm_views"."v_pf_access_work_unit" FROM anon, authenticated;
