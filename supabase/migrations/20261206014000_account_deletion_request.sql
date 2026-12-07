BEGIN;

-- The server must derive the UID from a verified, recently reauthenticated
-- Firebase caller. This RPC is intentionally restricted to the service role.
CREATE FUNCTION public.request_account_deletion_job(p_verified_uid text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  job_id uuid;
BEGIN
  IF nullif(btrim(p_verified_uid), '') IS NULL THEN
    RAISE EXCEPTION 'Verified identity required' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_verified_uid, 0));
  SELECT id INTO job_id FROM turfscore_deletion.jobs WHERE firebase_uid = p_verified_uid;
  IF FOUND THEN
    RETURN job_id;
  END IF;

  IF turfscore_deletion.identity_blocked(p_verified_uid) OR NOT EXISTS (
    SELECT FROM public.profiles WHERE firebase_uid = p_verified_uid AND deleted_at IS NULL
  ) THEN
    RAISE EXCEPTION 'Active TurfScore account required' USING ERRCODE = '42501';
  END IF;

  INSERT INTO turfscore_deletion.jobs(firebase_uid) VALUES (p_verified_uid)
  RETURNING id INTO job_id;
  RETURN job_id;
END;
$$;

REVOKE ALL ON FUNCTION public.request_account_deletion_job(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.request_account_deletion_job(text) TO service_role;

COMMIT;
