-- ============================================================================
-- R-345 (01/12, S-406), fase F3: i contatori dei pezzi diventano copie calcolate
-- dal DB a partire dalle righe degli scarichi (PrinterHarvestLine), in sola
-- lettura. Decisione dell'utente del 01/12: «Copie calcolate dal DB» — Inventory
-- (ordini, assemblaggi, copertura) e Finance (v_capacita_stampanti_mese) li
-- leggono ancora; le colonne si tolgono quando leggeranno le viste.
--
--   ProductionJob.quantityPrinted/quantityFailed          = buoni / non buoni delle righe del job
--   PrinterAssignment.partsProduced/partsRejected         = righe dei suoi scarichi per il suo job
--   PrinterAssignmentPart.partsProduced/partsRejected     = righe dei suoi scarichi per quel job
--   PrintRun.quantitySuccess/quantityFailed               = righe degli scarichi collegati alla run
--
-- Unico scrittore: le funzioni _pf_pieces_refresh_*, chiamate dai trigger su
-- righe, scarichi e cambio di job dell'assignment. Una guardia (BEFORE INSERT /
-- UPDATE) rimette il valore calcolato se qualcun altro prova a scriverli: le
-- scritture rimaste nel codice (incrementi, azzeramenti, correzioni a mano)
-- diventano innocue. Le verifiche a posteriori dello scarico restano vere:
-- dopo l'inserimento dello scarico il contatore vale già prima + pezzi.
--
-- Non ricalcola i dati esistenti: lo fa lo script
-- client/scripts/bonifica-2026-12-contatori-derivati.ts (dry-run, poi --apply).
-- Da applicare DOPO il deploy del codice F2 (che non azzera più i contatori
-- delle ristampe) e PRIMA del deploy del codice F3 (che smette di scriverli).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Ricalcolo. La variabile di transazione pf.pieces_refresh = 'on' solo durante
-- l'UPDATE: è il lasciapassare della guardia.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION "print-farm"._pf_pieces_refresh_job(p_job_id uuid)
RETURNS void
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_good int;
  v_bad int;
BEGIN
  IF p_job_id IS NULL THEN
    RETURN;
  END IF;
  SELECT coalesce(sum("partsAccepted"), 0), coalesce(sum("partsRejected"), 0)
    INTO v_good, v_bad
  FROM "print-farm"."PrinterHarvestLine"
  WHERE "productionJobId" = p_job_id;

  PERFORM set_config('pf.pieces_refresh', 'on', true);
  UPDATE "print-farm"."ProductionJob"
  SET "quantityPrinted" = v_good, "quantityFailed" = v_bad, "updatedAt" = now()
  WHERE id = p_job_id
    AND ("quantityPrinted" IS DISTINCT FROM v_good OR "quantityFailed" IS DISTINCT FROM v_bad);
  PERFORM set_config('pf.pieces_refresh', 'off', true);
END;
$$;

CREATE OR REPLACE FUNCTION "print-farm"._pf_pieces_refresh_assignment(p_assignment_id uuid)
RETURNS void
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_job uuid;
  v_good int;
  v_bad int;
BEGIN
  IF p_assignment_id IS NULL THEN
    RETURN;
  END IF;
  SELECT "productionJobId" INTO v_job FROM "print-farm"."PrinterAssignment" WHERE id = p_assignment_id;
  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- Come prima: il contatore dell'assignment è quello del suo job (per un piatto
  -- combinato le altre parti stanno sulle righe PrinterAssignmentPart).
  SELECT coalesce(sum(l."partsAccepted"), 0), coalesce(sum(l."partsRejected"), 0)
    INTO v_good, v_bad
  FROM "print-farm"."PrinterHarvestLine" l
  JOIN "print-farm"."PrinterHarvest" h ON h.id = l."harvestId"
  WHERE h."assignmentId" = p_assignment_id
    AND l."productionJobId" IS NOT DISTINCT FROM v_job;

  PERFORM set_config('pf.pieces_refresh', 'on', true);
  UPDATE "print-farm"."PrinterAssignment"
  SET "partsProduced" = v_good, "partsRejected" = v_bad, "updatedAt" = now()
  WHERE id = p_assignment_id
    AND ("partsProduced" IS DISTINCT FROM v_good OR "partsRejected" IS DISTINCT FROM v_bad);

  UPDATE "print-farm"."PrinterAssignmentPart" ap
  SET "partsProduced" = x.good, "partsRejected" = x.bad, "updatedAt" = now()
  FROM (
    SELECT p.id,
           coalesce(sum(l."partsAccepted"), 0)::int AS good,
           coalesce(sum(l."partsRejected"), 0)::int AS bad
    FROM "print-farm"."PrinterAssignmentPart" p
    LEFT JOIN "print-farm"."PrinterHarvest" h ON h."assignmentId" = p."assignmentId"
    LEFT JOIN "print-farm"."PrinterHarvestLine" l
      ON l."harvestId" = h.id AND l."productionJobId" = p."productionJobId"
    WHERE p."assignmentId" = p_assignment_id
    GROUP BY p.id
  ) x
  WHERE ap.id = x.id
    AND (ap."partsProduced" IS DISTINCT FROM x.good OR ap."partsRejected" IS DISTINCT FROM x.bad);
  PERFORM set_config('pf.pieces_refresh', 'off', true);
END;
$$;

CREATE OR REPLACE FUNCTION "print-farm"._pf_pieces_refresh_run(p_run_id uuid)
RETURNS void
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_good int;
  v_bad int;
BEGIN
  IF p_run_id IS NULL THEN
    RETURN;
  END IF;
  SELECT coalesce(sum(l."partsAccepted"), 0), coalesce(sum(l."partsRejected"), 0)
    INTO v_good, v_bad
  FROM "print-farm"."PrinterHarvestLine" l
  JOIN "print-farm"."PrinterHarvest" h ON h.id = l."harvestId"
  WHERE h."printRunId" = p_run_id;

  PERFORM set_config('pf.pieces_refresh', 'on', true);
  UPDATE "print-farm"."PrintRun"
  SET "quantitySuccess" = v_good, "quantityFailed" = v_bad, "updatedAt" = now()
  WHERE id = p_run_id
    AND ("quantitySuccess" IS DISTINCT FROM v_good OR "quantityFailed" IS DISTINCT FROM v_bad);
  PERFORM set_config('pf.pieces_refresh', 'off', true);
END;
$$;

-- ----------------------------------------------------------------------------
-- Guardie: fuori dal ricalcolo i contatori non cambiano (UPDATE) e partono da 0
-- (INSERT: una riga nuova non ha ancora scarichi).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION "print-farm".pf_pieces_guard_job()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF current_setting('pf.pieces_refresh', true) IS DISTINCT FROM 'on' THEN
    IF TG_OP = 'INSERT' THEN
      NEW."quantityPrinted" := 0;
      NEW."quantityFailed" := 0;
    ELSE
      NEW."quantityPrinted" := OLD."quantityPrinted";
      NEW."quantityFailed" := OLD."quantityFailed";
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION "print-farm".pf_pieces_guard_assignment()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF current_setting('pf.pieces_refresh', true) IS DISTINCT FROM 'on' THEN
    IF TG_OP = 'INSERT' THEN
      NEW."partsProduced" := 0;
      NEW."partsRejected" := 0;
    ELSE
      NEW."partsProduced" := OLD."partsProduced";
      NEW."partsRejected" := OLD."partsRejected";
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION "print-farm".pf_pieces_guard_run()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF current_setting('pf.pieces_refresh', true) IS DISTINCT FROM 'on' THEN
    IF TG_OP = 'INSERT' THEN
      NEW."quantitySuccess" := 0;
      NEW."quantityFailed" := 0;
    ELSE
      NEW."quantitySuccess" := OLD."quantitySuccess";
      NEW."quantityFailed" := OLD."quantityFailed";
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS pf_pieces_guard_job_ins ON "print-farm"."ProductionJob";
CREATE TRIGGER pf_pieces_guard_job_ins BEFORE INSERT ON "print-farm"."ProductionJob"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_guard_job();
DROP TRIGGER IF EXISTS pf_pieces_guard_job_upd ON "print-farm"."ProductionJob";
CREATE TRIGGER pf_pieces_guard_job_upd BEFORE UPDATE OF "quantityPrinted", "quantityFailed" ON "print-farm"."ProductionJob"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_guard_job();

DROP TRIGGER IF EXISTS pf_pieces_guard_assignment_ins ON "print-farm"."PrinterAssignment";
CREATE TRIGGER pf_pieces_guard_assignment_ins BEFORE INSERT ON "print-farm"."PrinterAssignment"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_guard_assignment();
DROP TRIGGER IF EXISTS pf_pieces_guard_assignment_upd ON "print-farm"."PrinterAssignment";
CREATE TRIGGER pf_pieces_guard_assignment_upd BEFORE UPDATE OF "partsProduced", "partsRejected" ON "print-farm"."PrinterAssignment"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_guard_assignment();

DROP TRIGGER IF EXISTS pf_pieces_guard_plate_part_ins ON "print-farm"."PrinterAssignmentPart";
CREATE TRIGGER pf_pieces_guard_plate_part_ins BEFORE INSERT ON "print-farm"."PrinterAssignmentPart"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_guard_assignment();
DROP TRIGGER IF EXISTS pf_pieces_guard_plate_part_upd ON "print-farm"."PrinterAssignmentPart";
CREATE TRIGGER pf_pieces_guard_plate_part_upd BEFORE UPDATE OF "partsProduced", "partsRejected" ON "print-farm"."PrinterAssignmentPart"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_guard_assignment();

DROP TRIGGER IF EXISTS pf_pieces_guard_run_ins ON "print-farm"."PrintRun";
CREATE TRIGGER pf_pieces_guard_run_ins BEFORE INSERT ON "print-farm"."PrintRun"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_guard_run();
DROP TRIGGER IF EXISTS pf_pieces_guard_run_upd ON "print-farm"."PrintRun"
;
CREATE TRIGGER pf_pieces_guard_run_upd BEFORE UPDATE OF "quantitySuccess", "quantityFailed" ON "print-farm"."PrintRun"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_guard_run();

-- ----------------------------------------------------------------------------
-- Quando ricalcolare.
--   righe (insert/update/delete): job vecchio e nuovo; assignment e run dello
--     scarico, se lo scarico esiste ancora;
--   scarico cancellato (annullamento): assignment e run (le righe se ne vanno a
--     cascata: il job lo ricalcola il trigger delle righe);
--   scarico spostato su un'altra run o assignment: vecchia e nuova;
--   job dell'assignment cambiato: l'assignment (le righe le sposta già
--     pf_assignment_relink_harvest_lines, che fa scattare il ricalcolo dei job).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION "print-farm".pf_pieces_on_line()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_harvest uuid;
  v_assignment uuid;
  v_run uuid;
BEGIN
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM "print-farm"._pf_pieces_refresh_job(OLD."productionJobId");
  END IF;
  IF TG_OP IN ('INSERT', 'UPDATE') AND (TG_OP = 'INSERT' OR NEW."productionJobId" IS DISTINCT FROM OLD."productionJobId") THEN
    PERFORM "print-farm"._pf_pieces_refresh_job(NEW."productionJobId");
  END IF;

  FOR v_harvest IN
    SELECT DISTINCT x FROM unnest(ARRAY[
      CASE WHEN TG_OP <> 'INSERT' THEN OLD."harvestId" END,
      CASE WHEN TG_OP <> 'DELETE' THEN NEW."harvestId" END
    ]) AS x WHERE x IS NOT NULL
  LOOP
    SELECT "assignmentId", "printRunId" INTO v_assignment, v_run
    FROM "print-farm"."PrinterHarvest" WHERE id = v_harvest;
    IF FOUND THEN
      PERFORM "print-farm"._pf_pieces_refresh_assignment(v_assignment);
      PERFORM "print-farm"._pf_pieces_refresh_run(v_run);
    END IF;
  END LOOP;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS pf_pieces_on_line ON "print-farm"."PrinterHarvestLine";
CREATE TRIGGER pf_pieces_on_line
  AFTER INSERT OR UPDATE OR DELETE ON "print-farm"."PrinterHarvestLine"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_on_line();

CREATE OR REPLACE FUNCTION "print-farm".pf_pieces_on_harvest()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM "print-farm"._pf_pieces_refresh_assignment(OLD."assignmentId");
    PERFORM "print-farm"._pf_pieces_refresh_run(OLD."printRunId");
  ELSE
    IF NEW."assignmentId" IS DISTINCT FROM OLD."assignmentId" THEN
      PERFORM "print-farm"._pf_pieces_refresh_assignment(OLD."assignmentId");
      PERFORM "print-farm"._pf_pieces_refresh_assignment(NEW."assignmentId");
    END IF;
    IF NEW."printRunId" IS DISTINCT FROM OLD."printRunId" THEN
      PERFORM "print-farm"._pf_pieces_refresh_run(OLD."printRunId");
      PERFORM "print-farm"._pf_pieces_refresh_run(NEW."printRunId");
    END IF;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS pf_pieces_on_harvest_delete ON "print-farm"."PrinterHarvest";
CREATE TRIGGER pf_pieces_on_harvest_delete
  AFTER DELETE ON "print-farm"."PrinterHarvest"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_on_harvest();
DROP TRIGGER IF EXISTS pf_pieces_on_harvest_move ON "print-farm"."PrinterHarvest";
CREATE TRIGGER pf_pieces_on_harvest_move
  AFTER UPDATE OF "assignmentId", "printRunId" ON "print-farm"."PrinterHarvest"
  FOR EACH ROW EXECUTE FUNCTION "print-farm".pf_pieces_on_harvest();

CREATE OR REPLACE FUNCTION "print-farm".pf_pieces_on_assignment_job()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  PERFORM "print-farm"._pf_pieces_refresh_assignment(NEW.id);
  RETURN NULL;
END;
$$;

-- Nome dopo «pf_assignment_relink_harvest_lines»: i trigger dello stesso evento
-- scattano in ordine alfabetico, prima si spostano le righe, poi si ricalcola.
DROP TRIGGER IF EXISTS pf_pieces_on_assignment_job ON "print-farm"."PrinterAssignment";
CREATE TRIGGER pf_pieces_on_assignment_job
  AFTER UPDATE OF "productionJobId" ON "print-farm"."PrinterAssignment"
  FOR EACH ROW
  WHEN (OLD."productionJobId" IS DISTINCT FROM NEW."productionJobId")
  EXECUTE FUNCTION "print-farm".pf_pieces_on_assignment_job();

COMMENT ON COLUMN "print-farm"."ProductionJob"."quantityPrinted" IS
  'Copia calcolata dal DB (R-345, F3): buoni delle righe PrinterHarvestLine del job. Sola lettura: le scritture dirette vengono ignorate.';
COMMENT ON COLUMN "print-farm"."ProductionJob"."quantityFailed" IS
  'Copia calcolata dal DB (R-345, F3): non buoni delle righe PrinterHarvestLine del job. Sola lettura.';
COMMENT ON COLUMN "print-farm"."PrinterAssignment"."partsProduced" IS
  'Copia calcolata dal DB (R-345, F3): buoni delle righe dei suoi scarichi per il suo job. Sola lettura.';
COMMENT ON COLUMN "print-farm"."PrinterAssignment"."partsRejected" IS
  'Copia calcolata dal DB (R-345, F3): non buoni delle righe dei suoi scarichi per il suo job. Sola lettura.';
COMMENT ON COLUMN "print-farm"."PrintRun"."quantitySuccess" IS
  'Copia calcolata dal DB (R-345, F3): buoni delle righe degli scarichi collegati alla run. Sola lettura.';
COMMENT ON COLUMN "print-farm"."PrintRun"."quantityFailed" IS
  'Copia calcolata dal DB (R-345, F3): non buoni delle righe degli scarichi collegati alla run. Sola lettura.';
