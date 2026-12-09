-- Accessi delle app senza Prisma (R-424), seconda parte.
--
-- `authenticated` non ha USAGE sullo schema public (chiuso apposta), quindi le app non
-- raggiungono public.app_session_touch/end via PostgREST. Ogni app ha già il suo schema
-- esposto e raggiungibile: lì una funzione sottile, security definer, chiama quella di
-- public con lo slug dell'app fisso. Così un'app non può nemmeno passare uno slug diverso.
-- Le funzioni di public restano l'unico posto con le regole e non sono più eseguibili
-- direttamente da authenticated.

DO $$
DECLARE
  m record;
BEGIN
  FOR m IN SELECT * FROM (VALUES
    ('finance', 'finance'),
    ('planner', 'planner'),
    ('marketing', 'marketing'),
    ('cs', 'customer-support')
  ) AS t(schema_name, app_slug)
  LOOP
    EXECUTE format($f$
      CREATE OR REPLACE FUNCTION %1$I.app_session_touch(
        p_device_id text,
        p_device_kind text DEFAULT 'DESKTOP',
        p_device_label text DEFAULT NULL,
        p_path text DEFAULT NULL,
        p_start_reason text DEFAULT 'ACTIVITY',
        p_shared_tablet boolean DEFAULT false
      )
      RETURNS uuid
      LANGUAGE sql
      SECURITY DEFINER
      SET search_path = ''
      AS $b$
        SELECT public.app_session_touch(%2$L, p_device_id, p_device_kind, p_device_label, p_path, p_start_reason, p_shared_tablet);
      $b$;
    $f$, m.schema_name, m.app_slug);

    EXECUTE format($f$
      CREATE OR REPLACE FUNCTION %1$I.app_session_end(p_device_id text)
      RETURNS void
      LANGUAGE sql
      SECURITY DEFINER
      SET search_path = ''
      AS $b$
        SELECT public.app_session_end(%2$L, p_device_id);
      $b$;
    $f$, m.schema_name, m.app_slug);

    EXECUTE format('REVOKE ALL ON FUNCTION %I.app_session_touch(text, text, text, text, text, boolean) FROM PUBLIC, anon', m.schema_name);
    EXECUTE format('REVOKE ALL ON FUNCTION %I.app_session_end(text) FROM PUBLIC, anon', m.schema_name);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %I.app_session_touch(text, text, text, text, text, boolean) TO authenticated', m.schema_name);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %I.app_session_end(text) TO authenticated', m.schema_name);
  END LOOP;
END
$$;

-- Le funzioni con le regole si usano solo attraverso quelle degli schemi delle app.
REVOKE EXECUTE ON FUNCTION public.app_session_touch(text, text, text, text, text, text, boolean) FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.app_session_end(text, text) FROM authenticated;

NOTIFY pgrst, 'reload schema';
