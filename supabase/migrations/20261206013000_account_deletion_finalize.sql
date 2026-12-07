BEGIN;

-- Call only after the worker has confirmed Firebase user deletion. Database
-- cleanup must already have committed. A retry after a lost response is safe.
CREATE FUNCTION public.finish_account_deletion_job(p_job_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  job turfscore_deletion.jobs%ROWTYPE;
BEGIN
  SELECT * INTO job FROM turfscore_deletion.jobs WHERE id = p_job_id FOR UPDATE;

  IF NOT FOUND THEN
    RETURN false;
  END IF;
  IF job.stage = 'completed' THEN
    RETURN true;
  END IF;
  IF job.stage <> 'database_cleaned' OR EXISTS (
    SELECT FROM public.profiles WHERE firebase_uid = job.firebase_uid
  ) THEN
    RAISE EXCEPTION 'Account database cleanup is incomplete' USING ERRCODE = '55000';
  END IF;

  INSERT INTO turfscore_deletion.revoked_identities AS existing (uid_digest, expires_at)
  VALUES (pg_catalog.sha256(pg_catalog.convert_to(job.firebase_uid, 'UTF8')),
          pg_catalog.clock_timestamp() + interval '24 hours')
  ON CONFLICT (uid_digest) DO UPDATE
    SET expires_at = greatest(existing.expires_at, excluded.expires_at);

  UPDATE turfscore_deletion.jobs
  SET stage = 'completed', firebase_uid = NULL, completed_at = pg_catalog.clock_timestamp()
  WHERE id = p_job_id;
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.finish_account_deletion_job(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finish_account_deletion_job(uuid) TO service_role;

COMMIT;
