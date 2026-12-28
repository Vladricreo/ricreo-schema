-- «Pausa invernale» dei file (R-538) [utente 28/12]: uno stato che toglie un file dalla produzione
-- finché non si riattiva. Progetto: docs/superpowers/specs/2026-12-28-pausa-invernale-file-design.md
-- (repo Print Farm). Da applicare prima del codice che la usa.
--
-- Nessuna istruzione qui sotto usa il valore nuovo come enum (solo come testo): nella stessa
-- transazione di ADD VALUE Postgres lo rifiuterebbe.

-- ─── 1) Stato nuovo ─────────────────────────────────────────────────────────
ALTER TYPE "print-farm"."FileStatus" ADD VALUE IF NOT EXISTS 'WINTER_PAUSED';

-- ─── 2) Stato da ridare alla riattivazione ──────────────────────────────────
CREATE TABLE IF NOT EXISTS "print-farm"."ProjectFileWinterPause" (
    "fileId" UUID NOT NULL,
    "previousStatus" "print-farm"."FileStatus" NOT NULL,
    "pausedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "pausedBy" VARCHAR(120),

    CONSTRAINT "ProjectFileWinterPause_pkey" PRIMARY KEY ("fileId"),
    CONSTRAINT "ProjectFileWinterPause_fileId_fkey" FOREIGN KEY ("fileId")
      REFERENCES "print-farm"."ProjectThreeMFFile" ("id") ON DELETE CASCADE ON UPDATE CASCADE
);

-- La usa solo l'app (Prisma): anon e authenticated non vedono nulla.
ALTER TABLE "print-farm"."ProjectFileWinterPause" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "print-farm"."ProjectFileWinterPause" FROM anon, authenticated;

-- ─── 3) Ristampa urgente allo scarico ───────────────────────────────────────
-- Prima prendeva il file del job senza guardarne lo stato. Con un file archiviato resta com'era:
-- c'è una versione nuova e l'avvio la sceglie da solo. Corpo identico a quello in produzione al
-- 28/12, più il controllo.
CREATE OR REPLACE FUNCTION "print-farm"._pf_harvest_urgent_next(
  p_job_id uuid, p_printer_id uuid, p_serial text, p_material text, p_color text,
  p_exclude_id uuid, p_failure_streak boolean, p_template jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  j record;
  f record;
  v_cap int;
  v_remaining int;
  v_outstanding int;
  v_need int;
  e record;
  v_parts int;
  v_payload jsonb;
  v_id uuid;
BEGIN
  SELECT id, quantity, "quantityPrinted" INTO j FROM "print-farm"."ProductionJob" WHERE id = p_job_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('action', 'none', 'reason', 'job_not_found'); END IF;
  SELECT f2.id, f2."partCount", f2.status::text AS status INTO f
  FROM "print-farm"."_JobsToFiles" x JOIN "print-farm"."ProjectThreeMFFile" f2 ON f2.id = x."B"
  WHERE x."A" = p_job_id ORDER BY f2.version DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('action', 'none', 'reason', 'no_file'); END IF;

  v_cap := CASE WHEN coalesce(f."partCount", 0) > 0 THEN f."partCount" ELSE 1 END;
  v_remaining := greatest(0, coalesce(j.quantity, 0) - coalesce(j."quantityPrinted", 0));
  IF v_remaining <= 0 THEN RETURN jsonb_build_object('action', 'none', 'reason', 'job_complete'); END IF;

  SELECT coalesce(sum(greatest(0, coalesce("partsExpected", 0) - (coalesce("partsProduced", 0) + coalesce("partsRejected", 0)))), 0)
  INTO v_outstanding
  FROM "print-farm"."PrinterAssignment"
  WHERE "productionJobId" = p_job_id
    AND status::text IN ('SCHEDULED', 'QUEUED', 'PRINTING', 'TO_HARVEST')
    AND (p_exclude_id IS NULL OR id <> p_exclude_id);

  v_need := v_remaining - v_outstanding;
  IF v_need <= 0 THEN RETURN jsonb_build_object('action', 'none', 'reason', 'planned_enough'); END IF;
  -- R-538: con un file rifiutato o in pausa invernale non si ristampa. Il residuo lo prende
  -- il giro dello scheduler, che gli scarti fanno partire subito, con un file valido.
  IF f.status IN ('REJECTED', 'WINTER_PAUSED') THEN
    RETURN jsonb_build_object('action', 'none', 'reason', 'file_' || lower(f.status), 'need', v_need);
  END IF;
  IF coalesce(p_failure_streak, false) THEN
    RETURN jsonb_build_object('action', 'none', 'reason', 'failure_streak', 'need', v_need);
  END IF;

  SELECT id, "productionJobId", "partsExpected" INTO e
  FROM "print-farm"."PrinterAssignment"
  WHERE "printerId" = p_printer_id AND status = 'SCHEDULED'
  ORDER BY "queuePosition" ASC, "scheduledAt" ASC NULLS LAST
  LIMIT 1
  FOR UPDATE;

  IF FOUND AND e."productionJobId" IS NOT NULL AND e."productionJobId" <> p_job_id THEN
    RETURN jsonb_build_object('action', 'none', 'reason', 'foreign_scheduled', 'need', v_need);
  END IF;

  v_parts := CASE WHEN e.id IS NOT NULL THEN least(v_cap, coalesce(e."partsExpected", 0) + v_need)
                  ELSE least(v_cap, v_need) END;
  v_payload := "print-farm"._pf_harvest_start_payload(f.id, p_serial, v_parts, p_template);

  IF e.id IS NOT NULL THEN
    UPDATE "print-farm"."PrinterAssignment"
    SET "productionJobId" = p_job_id, "queuePosition" = 0, status = 'SCHEDULED', "scheduledAt" = now(),
        "partsExpected" = v_parts, "materialRequired" = p_material, "colorRequired" = p_color,
        "startPayload" = v_payload,
        notes = 'Replanned by harvest (bulk-single rejects) - urgent next job',
        "updatedAt" = now()
    WHERE id = e.id;
    RETURN jsonb_build_object('action', 'updated', 'assignmentId', e.id, 'parts', v_parts,
                              'previousParts', e."partsExpected");
  END IF;

  INSERT INTO "print-farm"."PrinterAssignment" (
    id, "productionJobId", "printerId", "queuePosition", status, "scheduledAt", "partsExpected",
    "materialRequired", "colorRequired", "startPayload", notes, "updatedAt"
  ) VALUES (
    gen_random_uuid(), p_job_id, p_printer_id, 0, 'SCHEDULED', now(), v_parts,
    p_material, p_color, v_payload, 'Replanned by harvest (bulk-single rejects) - created urgent next job', now()
  ) RETURNING id INTO v_id;
  RETURN jsonb_build_object('action', 'created', 'assignmentId', v_id, 'parts', v_parts);
END;
$$;

-- ─── 4) Costo di stampa ─────────────────────────────────────────────────────
-- Il costo di tempo ed energia viene dal file della parte (Approvato, poi Bozza). Un pezzo che ha
-- solo file in pausa lo perderebbe: ora valgono anche quelli, dopo gli altri due. Cambia solo il
-- filtro, quindi si parte dalla definizione attuale; se non è quella attesa la migrazione si ferma.
DO $$
DECLARE
  v_view constant regclass := 'inventory_views.v_product_pricing_summary'::regclass;
  v_old constant text :=
    '(f.status = ANY (ARRAY[''APPROVED''::"print-farm"."FileStatus", ''DRAFT''::"print-farm"."FileStatus"]))';
  v_new constant text :=
    '((f.status)::text = ANY (ARRAY[''APPROVED''::text, ''DRAFT''::text, ''WINTER_PAUSED''::text]))';
  v_def text;
BEGIN
  -- pg_get_viewdef qualifica i nomi in base al search_path: qui è fisso.
  PERFORM set_config('search_path', 'public', true);
  v_def := pg_get_viewdef(v_view);
  IF position('WINTER_PAUSED' IN v_def) > 0 THEN
    RETURN;
  END IF;
  IF (length(v_def) - length(replace(v_def, v_old, ''))) <> length(v_old) THEN
    RAISE EXCEPTION 'v_product_pricing_summary: filtro sullo stato del file non trovato (o presente più volte)';
  END IF;
  EXECUTE 'CREATE OR REPLACE VIEW inventory_views.v_product_pricing_summary AS ' || replace(v_def, v_old, v_new);
END $$;
