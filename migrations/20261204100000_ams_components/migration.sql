-- Componenti AMS (04/12/2026), fase 1: ogni AMS ha un'identità per seriale e uno storico dei montaggi
-- tenuto da un trigger su "PrinterAmsUnit" (il backend non cambia).
-- Solo tabelle, enum, una colonna nullable e trigger nuovi. Va applicata prima del deploy del client che la legge. Ripetibile.

SET lock_timeout = '5s';
BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                 WHERE n.nspname = 'print-farm' AND t.typname = 'ComponentType') THEN
    CREATE TYPE "print-farm"."ComponentType" AS ENUM ('AMS', 'AMS_LITE', 'AMS_2_PRO', 'AMS_HT');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                 WHERE n.nspname = 'print-farm' AND t.typname = 'ComponentMountSource') THEN
    CREATE TYPE "print-farm"."ComponentMountSource" AS ENUM ('AUTO', 'BACKFILL');
  END IF;
END $$;

-- Un pezzo fisico, identificato dal seriale.
CREATE TABLE IF NOT EXISTS "print-farm"."Component" (
  "id"           UUID                         NOT NULL DEFAULT gen_random_uuid(),
  "type"         "print-farm"."ComponentType" NOT NULL,
  "serialNumber" TEXT                         NOT NULL,
  "firstSeenAt"  TIMESTAMPTZ(6)               NOT NULL DEFAULT now(),
  "createdAt"    TIMESTAMPTZ(6)               NOT NULL DEFAULT now(),
  "updatedAt"    TIMESTAMPTZ(6)               NOT NULL DEFAULT now(),
  CONSTRAINT "Component_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX IF NOT EXISTS "Component_serialNumber_key" ON "print-farm"."Component" ("serialNumber");
ALTER TABLE "print-farm"."Component" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "print-farm"."Component" FROM anon, authenticated;

-- Dove e quando un componente è stato montato. amsId NULL = posizione non nota (solo storico).
CREATE TABLE IF NOT EXISTS "print-farm"."ComponentMount" (
  "id"          UUID                               NOT NULL DEFAULT gen_random_uuid(),
  "componentId" UUID                               NOT NULL,
  "printerId"   UUID                               NOT NULL,
  "amsId"       INTEGER,
  "mountedAt"   TIMESTAMPTZ(6)                     NOT NULL,
  "unmountedAt" TIMESTAMPTZ(6),
  "source"      "print-farm"."ComponentMountSource" NOT NULL,
  "createdAt"   TIMESTAMPTZ(6)                     NOT NULL DEFAULT now(),
  CONSTRAINT "ComponentMount_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "ComponentMount_componentId_fkey" FOREIGN KEY ("componentId")
    REFERENCES "print-farm"."Component" ("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "ComponentMount_printerId_fkey" FOREIGN KEY ("printerId")
    REFERENCES "print-farm"."Printer" ("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "ComponentMount_range_check" CHECK ("unmountedAt" IS NULL OR "unmountedAt" >= "mountedAt")
);
-- Un componente ha al massimo un montaggio aperto; una posizione ha al massimo un montaggio aperto.
CREATE UNIQUE INDEX IF NOT EXISTS "ComponentMount_open_component_key"
  ON "print-farm"."ComponentMount" ("componentId") WHERE "unmountedAt" IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS "ComponentMount_open_position_key"
  ON "print-farm"."ComponentMount" ("printerId", "amsId") WHERE "unmountedAt" IS NULL AND "amsId" IS NOT NULL;
CREATE INDEX IF NOT EXISTS "ComponentMount_printerId_mountedAt_idx"
  ON "print-farm"."ComponentMount" ("printerId", "mountedAt");
ALTER TABLE "print-farm"."ComponentMount" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "print-farm"."ComponentMount" FROM anon, authenticated;

-- Collegamento dall'unità AMS al suo componente (lo scrive il trigger).
ALTER TABLE "print-farm"."PrinterAmsUnit" ADD COLUMN IF NOT EXISTS "componentId" UUID;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = '"print-farm"."PrinterAmsUnit"'::regclass
                 AND conname = 'PrinterAmsUnit_componentId_fkey') THEN
    ALTER TABLE "print-farm"."PrinterAmsUnit"
      ADD CONSTRAINT "PrinterAmsUnit_componentId_fkey" FOREIGN KEY ("componentId")
      REFERENCES "print-farm"."Component" ("id") ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;
END $$;
CREATE INDEX IF NOT EXISTS "PrinterAmsUnit_componentId_idx" ON "print-farm"."PrinterAmsUnit" ("componentId");

-- Backfill dei dati esistenti (una volta sola, ripetibile). Sta PRIMA dei trigger: l'UPDATE di "componentId" non li fa scattare
-- (e non tocca seriale, modello, posizione o stampante). Stesso filtro "seriale ignoto" del trigger, su unità e su moduli.
-- Appoggio: unità e moduli AMS con seriale valido, già normalizzati.
DROP TABLE IF EXISTS pg_temp.pf_tmp_ams_units;
DROP TABLE IF EXISTS pg_temp.pf_tmp_ams_modules;

CREATE TEMP TABLE pf_tmp_ams_units AS
SELECT u."id", u."printerId", u."amsId", btrim(u."serialNumber") AS serial,
       CASE u."amsModel"::text
         WHEN 'AMS' THEN 'AMS' WHEN 'AMS_LITE' THEN 'AMS_LITE'
         WHEN 'AMS_2_PRO' THEN 'AMS_2_PRO' WHEN 'AMS_HT' THEN 'AMS_HT'
       END::"print-farm"."ComponentType" AS "type", u."createdAt", u."updatedAt"
FROM "print-farm"."PrinterAmsUnit" u
WHERE u."amsModel"::text IN ('AMS', 'AMS_LITE', 'AMS_2_PRO', 'AMS_HT')
  AND NULLIF(btrim(u."serialNumber"), '') IS NOT NULL
  AND btrim(u."serialNumber") !~* '^(n/?a|null|none|0+)$';

-- Moduli AMS del firmware: n3f = AMS 2 Pro, n3s e ams_ht = AMS HT, ams = AMS, ams_f1 e ams_lite = AMS Lite.
CREATE TEMP TABLE pf_tmp_ams_modules AS
SELECT m."id", m."printerId", btrim(m."serialNumber") AS serial,
       CASE split_part(m."name", '/', 1)
         WHEN 'n3f' THEN 'AMS_2_PRO'
         WHEN 'n3s' THEN 'AMS_HT'
         WHEN 'ams_ht' THEN 'AMS_HT'
         WHEN 'ams' THEN 'AMS'
         ELSE 'AMS_LITE'
       END::"print-farm"."ComponentType" AS "type",
       CASE WHEN split_part(m."name", '/', 2) ~ '^[0-9]{1,3}$' AND split_part(m."name", '/', 2)::int < 128
            THEN split_part(m."name", '/', 2)::int END AS "amsId",
       m."isCurrent", m."firstSeenAt", m."removedAt"
FROM "print-farm"."PrinterHardwareModule" m
WHERE m."name" ~ '^(ams_ht|ams_f1|ams_lite|n3f|n3s|ams)/[0-9]+$'
  AND NULLIF(btrim(m."serialNumber"), '') IS NOT NULL
  AND btrim(m."serialNumber") !~* '^(n/?a|null|none|0+)$';

-- Un componente per seriale. Tipo: modulo corrente con quel seriale, altrimenti unità, altrimenti modulo più recente.
-- firstSeenAt: il minimo fra la prima vista dei moduli e la creazione dell'unità.
INSERT INTO "print-farm"."Component" ("type", "serialNumber", "firstSeenAt")
SELECT t."type", s.serial, s."firstSeenAt"
FROM (
  SELECT serial, min(seen) AS "firstSeenAt" FROM (
    SELECT serial, "createdAt" AS seen FROM pf_tmp_ams_units
    UNION ALL
    SELECT serial, "firstSeenAt" AS seen FROM pf_tmp_ams_modules
  ) a GROUP BY serial
) s
JOIN LATERAL (
  SELECT x."type" FROM (
    SELECT "type", 1 AS prio, "firstSeenAt" AS at FROM pf_tmp_ams_modules WHERE serial = s.serial AND "isCurrent"
    UNION ALL
    SELECT "type", 2, "updatedAt" FROM pf_tmp_ams_units WHERE serial = s.serial
    UNION ALL
    SELECT "type", 3, "firstSeenAt" FROM pf_tmp_ams_modules WHERE serial = s.serial
  ) x
  ORDER BY x.prio, x.at DESC
  LIMIT 1
) t ON true
ON CONFLICT ("serialNumber") DO NOTHING;

-- Montaggio aperto per ogni seriale presente su unità (se compare su più righe vale la più recente per updatedAt).
-- mountedAt = prima vista del modulo con lo stesso seriale sulla stessa stampante, altrimenti creazione dell'unità.
INSERT INTO "print-farm"."ComponentMount" ("componentId", "printerId", "amsId", "mountedAt", "source")
SELECT c."id", u."printerId", u."amsId",
       COALESCE((SELECT min(m."firstSeenAt") FROM pf_tmp_ams_modules m
                 WHERE m.serial = u.serial AND m."printerId" = u."printerId"), u."createdAt"),
       'BACKFILL'
FROM (
  SELECT DISTINCT ON (serial) * FROM pf_tmp_ams_units ORDER BY serial, "updatedAt" DESC, "id"
) u
JOIN "print-farm"."Component" c ON c."serialNumber" = u.serial
WHERE NOT EXISTS (SELECT 1 FROM "print-farm"."ComponentMount" o
                  WHERE o."componentId" = c."id" AND o."unmountedAt" IS NULL)
ON CONFLICT DO NOTHING;

-- Montaggio chiuso per ogni modulo AMS rimosso (posizione nota solo se l'indice del nome è < 128).
INSERT INTO "print-farm"."ComponentMount" ("componentId", "printerId", "amsId", "mountedAt", "unmountedAt", "source")
SELECT d."componentId", d."printerId", d."amsId", d."mountedAt", d."unmountedAt", 'BACKFILL'
FROM (
  SELECT DISTINCT ON (c."id", m."printerId", m."firstSeenAt")
         c."id" AS "componentId", m."printerId", m."amsId", m."firstSeenAt" AS "mountedAt",
         GREATEST(m."removedAt", m."firstSeenAt") AS "unmountedAt"
  FROM pf_tmp_ams_modules m
  JOIN "print-farm"."Component" c ON c."serialNumber" = m.serial
  WHERE m."removedAt" IS NOT NULL
  ORDER BY c."id", m."printerId", m."firstSeenAt", m."removedAt" DESC
) d
WHERE NOT EXISTS (SELECT 1 FROM "print-farm"."ComponentMount" x
                  WHERE x."componentId" = d."componentId" AND x."printerId" = d."printerId"
                    AND x."mountedAt" = d."mountedAt")
ON CONFLICT DO NOTHING;

-- Collegamento unità -> componente, per seriale.
UPDATE "print-farm"."PrinterAmsUnit" pu SET "componentId" = c."id"
FROM pf_tmp_ams_units u
JOIN "print-farm"."Component" c ON c."serialNumber" = u.serial
WHERE pu."id" = u."id" AND pu."componentId" IS DISTINCT FROM c."id";

DROP TABLE pg_temp.pf_tmp_ams_units;
DROP TABLE pg_temp.pf_tmp_ams_modules;

-- Trigger BEFORE: tiene allineati componente e montaggi al seriale scritto sull'unità.
-- Seriale ignoto o segnaposto del firmware (vuoto, N/A, null, none, 0000) = niente da fare (non vuol dire AMS tolta).
-- Su INSERT, se la posizione esiste già l'inserimento andrà in conflitto e diventerà un UPDATE (upsert della
-- telemetria): si esce subito, ci pensa il trigger UPDATE con il suo WHEN. Chiusura prima dell'apertura,
-- così uno scambio di posizione non viola gli indici unici parziali.
CREATE OR REPLACE FUNCTION "print-farm".pf_ams_unit_component_sync() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  v_serial text := NULLIF(btrim(NEW."serialNumber"), '');
  v_type   "print-farm"."ComponentType" := CASE NEW."amsModel"::text
    WHEN 'AMS' THEN 'AMS' WHEN 'AMS_LITE' THEN 'AMS_LITE'
    WHEN 'AMS_2_PRO' THEN 'AMS_2_PRO' WHEN 'AMS_HT' THEN 'AMS_HT'
  END::"print-farm"."ComponentType";
  v_id     uuid;
  v_old    "print-farm"."ComponentType";
BEGIN
  IF v_serial IS NULL OR v_serial ~* '^(n/?a|null|none|0+)$' THEN
    RETURN NEW;
  END IF;

  -- Riga vecchia (l'AMS è stata spostata altrove e questa riga non è stata ripulita): seriale, posizione e stampante
  -- non cambiano, quindi non si toccano montaggi e collegamento; al massimo si aggiorna il tipo del componente.
  IF TG_OP = 'UPDATE'
     AND NULLIF(btrim(OLD."serialNumber"), '') IS NOT DISTINCT FROM v_serial
     AND OLD."amsId" IS NOT DISTINCT FROM NEW."amsId"
     AND OLD."printerId" IS NOT DISTINCT FROM NEW."printerId" THEN
    IF v_type IS NOT NULL THEN
      UPDATE "print-farm"."Component" SET "type" = v_type, "updatedAt" = now()
       WHERE "serialNumber" = v_serial AND "type" IS DISTINCT FROM v_type;
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' AND EXISTS (SELECT 1 FROM "print-farm"."PrinterAmsUnit" u
                                  WHERE u."printerId" = NEW."printerId" AND u."amsId" = NEW."amsId") THEN
    RETURN NEW;
  END IF;

  SELECT c.id, c."type" INTO v_id, v_old FROM "print-farm"."Component" c WHERE c."serialNumber" = v_serial;
  IF v_id IS NULL THEN
    -- Modello non riconosciuto e componente nuovo: niente tipo, niente componente.
    IF v_type IS NULL THEN
      RETURN NEW;
    END IF;
    INSERT INTO "print-farm"."Component" ("type", "serialNumber") VALUES (v_type, v_serial)
    ON CONFLICT ("serialNumber") DO NOTHING;
    SELECT c.id, c."type" INTO v_id, v_old FROM "print-farm"."Component" c WHERE c."serialNumber" = v_serial;
  END IF;
  IF v_type IS NOT NULL AND v_old IS DISTINCT FROM v_type THEN
    UPDATE "print-farm"."Component" SET "type" = v_type, "updatedAt" = now() WHERE id = v_id;
  END IF;
  NEW."componentId" := v_id;

  IF EXISTS (SELECT 1 FROM "print-farm"."ComponentMount" m
             WHERE m."componentId" = v_id AND m."unmountedAt" IS NULL
               AND m."printerId" = NEW."printerId" AND m."amsId" IS NOT DISTINCT FROM NEW."amsId") THEN
    RETURN NEW;
  END IF;

  UPDATE "print-farm"."ComponentMount" SET "unmountedAt" = now()
   WHERE "componentId" = v_id AND "unmountedAt" IS NULL;
  UPDATE "print-farm"."ComponentMount" SET "unmountedAt" = now()
   WHERE "printerId" = NEW."printerId" AND "amsId" = NEW."amsId" AND "unmountedAt" IS NULL;
  INSERT INTO "print-farm"."ComponentMount" ("componentId", "printerId", "amsId", "mountedAt", "source")
  VALUES (v_id, NEW."printerId", NEW."amsId", now(), 'AUTO')
  ON CONFLICT DO NOTHING;

  RETURN NEW;
END $$;

-- Trigger AFTER DELETE: riga tolta = montaggio chiuso.
CREATE OR REPLACE FUNCTION "print-farm".pf_ams_unit_component_unmount() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF OLD."componentId" IS NOT NULL THEN
    UPDATE "print-farm"."ComponentMount" SET "unmountedAt" = now()
     WHERE "componentId" = OLD."componentId" AND "printerId" = OLD."printerId"
       AND "amsId" IS NOT DISTINCT FROM OLD."amsId" AND "unmountedAt" IS NULL;
  END IF;
  RETURN OLD;
END $$;

-- Il WHEN evita di eseguire la funzione sulla telemetria (l'UPDATE ogni pochi secondi che riscrive lo stesso seriale).
DROP TRIGGER IF EXISTS pf_ams_unit_component_ins ON "print-farm"."PrinterAmsUnit";
CREATE TRIGGER pf_ams_unit_component_ins BEFORE INSERT ON "print-farm"."PrinterAmsUnit"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_ams_unit_component_sync();

DROP TRIGGER IF EXISTS pf_ams_unit_component_upd ON "print-farm"."PrinterAmsUnit";
CREATE TRIGGER pf_ams_unit_component_upd
  BEFORE UPDATE OF "serialNumber", "amsModel", "amsId", "printerId" ON "print-farm"."PrinterAmsUnit"
  FOR EACH ROW
  WHEN (OLD."serialNumber" IS DISTINCT FROM NEW."serialNumber"
     OR OLD."amsModel" IS DISTINCT FROM NEW."amsModel"
     OR OLD."amsId" IS DISTINCT FROM NEW."amsId"
     OR OLD."printerId" IS DISTINCT FROM NEW."printerId")
  EXECUTE FUNCTION "print-farm".pf_ams_unit_component_sync();

DROP TRIGGER IF EXISTS pf_ams_unit_component_del ON "print-farm"."PrinterAmsUnit";
CREATE TRIGGER pf_ams_unit_component_del AFTER DELETE ON "print-farm"."PrinterAmsUnit"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_ams_unit_component_unmount();

COMMIT;
