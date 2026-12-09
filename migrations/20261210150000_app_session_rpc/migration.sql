-- Accessi delle app senza Prisma (R-424): Finance, Planner, Marketing, Customer support…
--
-- Queste app parlano col DB solo via Supabase (PostgREST) con l'utente collegato, e
-- inventory."AppSession" resta chiusa (RLS, niente grant ad anon/authenticated, schema
-- inventory non esposto). Due funzioni security definer fanno da unica porta:
-- - l'utente si ricava da auth.uid() (public."User"."authUserId"), mai dal chiamante;
-- - si scrivono e chiudono solo le righe dell'app passata; Inventory e Print Farm sono
--   escluse perché scrivono le loro con la connessione del proprietario;
-- - stesse regole di Inventory (`src/lib/activity/app-session-plan.ts`): fine dopo
--   10 minuti senza segni all'ultimo segno, cambio persona sullo stesso dispositivo,
--   doppioni chiusi, lock per dispositivo;
-- - non restituiscono dati della tabella, solo l'id della sessione.

CREATE OR REPLACE FUNCTION public.app_session_touch(
  p_app text,
  p_device_id text,
  p_device_kind text DEFAULT 'DESKTOP',
  p_device_label text DEFAULT NULL,
  p_path text DEFAULT NULL,
  p_start_reason text DEFAULT 'ACTIVITY',
  p_shared_tablet boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user integer;
  v_now timestamptz := now();
  v_idle constant interval := interval '10 minutes';
  v_path text;
  v_keep uuid;
  v_id uuid;
  r record;
BEGIN
  IF p_app IS NULL OR p_app IN ('inventory', 'print-farm')
     OR NOT EXISTS (SELECT 1 FROM public."RicreoApp" a WHERE a.slug = p_app) THEN
    RAISE EXCEPTION 'app_session_touch: app non valida (%)', p_app USING ERRCODE = '22023';
  END IF;
  IF p_device_id IS NULL OR p_device_id !~ '^[A-Za-z0-9-]{8,64}$' THEN
    RAISE EXCEPTION 'app_session_touch: dispositivo non valido' USING ERRCODE = '22023';
  END IF;
  IF p_device_kind IS NULL OR p_device_kind NOT IN ('SHARED_TABLET', 'TABLET', 'PHONE', 'DESKTOP') THEN
    RAISE EXCEPTION 'app_session_touch: tipo di dispositivo non valido (%)', p_device_kind USING ERRCODE = '22023';
  END IF;
  IF p_start_reason IS NULL OR p_start_reason NOT IN ('LOGIN', 'TABLET_SWITCH', 'ACTIVITY') THEN
    RAISE EXCEPTION 'app_session_touch: motivo di inizio non valido (%)', p_start_reason USING ERRCODE = '22023';
  END IF;

  SELECT u.id INTO v_user FROM public."User" u WHERE u."authUserId" = auth.uid();
  IF v_user IS NULL THEN
    RETURN NULL; -- non collegato o senza riga in public."User": niente da registrare
  END IF;

  v_path := CASE WHEN p_path LIKE '/%' THEN left(p_path, 300) END;

  PERFORM pg_advisory_xact_lock(hashtext('app-session:' || p_device_id)::bigint);

  FOR r IN
    SELECT s.id, s."userId", s."deviceId", GREATEST(s."lastSeenAt", s."startedAt") AS last_seen
    FROM inventory."AppSession" s
    WHERE s.app = p_app
      AND s."endedAt" IS NULL
      AND (s."userId" = v_user OR s."deviceId" = p_device_id)
    ORDER BY GREATEST(s."lastSeenAt", s."startedAt") DESC
  LOOP
    IF v_now - r.last_seen > v_idle THEN
      UPDATE inventory."AppSession"
        SET "endedAt" = r.last_seen, "endReason" = 'IDLE', "updatedAt" = v_now
        WHERE id = r.id AND "endedAt" IS NULL;
    ELSIF r."deviceId" = p_device_id AND r."userId" <> v_user THEN
      UPDATE inventory."AppSession"
        SET "endedAt" = r.last_seen,
            "endReason" = (CASE WHEN p_shared_tablet THEN 'TABLET_SWITCH' ELSE 'OTHER_LOGIN' END)::inventory."AppSessionEndReason",
            "updatedAt" = v_now
        WHERE id = r.id AND "endedAt" IS NULL;
    ELSIF r."deviceId" = p_device_id THEN
      IF v_keep IS NULL THEN
        v_keep := r.id; -- la più recente continua
      ELSE
        UPDATE inventory."AppSession"
          SET "endedAt" = r.last_seen, "endReason" = 'IDLE', "updatedAt" = v_now
          WHERE id = r.id AND "endedAt" IS NULL;
      END IF;
    END IF;
    -- Stessa persona su un altro dispositivo, ancora attiva: resta aperta.
  END LOOP;

  IF v_keep IS NOT NULL THEN
    UPDATE inventory."AppSession"
      SET "lastSeenAt" = v_now,
          "deviceKind" = p_device_kind::inventory."AppDeviceKind",
          "deviceLabel" = left(p_device_label, 120),
          "lastPath" = COALESCE(v_path, "lastPath"),
          "pageViews" = "pageViews" + (CASE WHEN v_path IS NOT NULL AND v_path IS DISTINCT FROM "lastPath" THEN 1 ELSE 0 END),
          "updatedAt" = v_now
      WHERE id = v_keep;
    RETURN v_keep;
  END IF;

  INSERT INTO inventory."AppSession" (
    id, app, "userId", "deviceId", "deviceKind", "deviceLabel",
    "startedAt", "lastSeenAt", "startReason", "lastPath", "pageViews", "updatedAt"
  ) VALUES (
    gen_random_uuid(), p_app, v_user, p_device_id, p_device_kind::inventory."AppDeviceKind", left(p_device_label, 120),
    v_now, v_now, p_start_reason::inventory."AppSessionStartReason", v_path, (CASE WHEN v_path IS NULL THEN 0 ELSE 1 END), v_now
  )
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

-- «Esci»: chiude la sessione della persona collegata su questo dispositivo, adesso
-- (LOGOUT) o al suo ultimo segno se era già ferma da più di 10 minuti (IDLE).
CREATE OR REPLACE FUNCTION public.app_session_end(p_app text, p_device_id text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user integer;
  v_now timestamptz := now();
BEGIN
  IF p_app IS NULL OR p_app IN ('inventory', 'print-farm') OR p_device_id IS NULL THEN
    RETURN;
  END IF;
  SELECT u.id INTO v_user FROM public."User" u WHERE u."authUserId" = auth.uid();
  IF v_user IS NULL THEN
    RETURN;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('app-session:' || p_device_id)::bigint);

  UPDATE inventory."AppSession" s
    SET "endedAt" = CASE WHEN v_now - GREATEST(s."lastSeenAt", s."startedAt") > interval '10 minutes'
                         THEN GREATEST(s."lastSeenAt", s."startedAt") ELSE v_now END,
        "endReason" = (CASE WHEN v_now - GREATEST(s."lastSeenAt", s."startedAt") > interval '10 minutes'
                            THEN 'IDLE' ELSE 'LOGOUT' END)::inventory."AppSessionEndReason",
        "updatedAt" = v_now
    WHERE s.app = p_app
      AND s."userId" = v_user
      AND s."deviceId" = p_device_id
      AND s."endedAt" IS NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.app_session_touch(text, text, text, text, text, text, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.app_session_end(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.app_session_touch(text, text, text, text, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.app_session_end(text, text) TO authenticated;
