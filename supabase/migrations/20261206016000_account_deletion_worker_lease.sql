BEGIN;

-- next_attempt_at doubles as lease expiry. A worker crash leaves the job
-- eligible for another attempt after the lease expires.
CREATE FUNCTION public.lease_account_deletion_job()
RETURNS TABLE(id uuid, firebase_uid text, stage text)
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
  WITH candidate AS (
    SELECT job.id
    FROM turfscore_deletion.jobs job
    WHERE job.stage <> 'completed'
      AND job.next_attempt_at <= pg_catalog.statement_timestamp()
    ORDER BY job.next_attempt_at, job.requested_at, job.id
    LIMIT 1
    FOR UPDATE SKIP LOCKED
  )
  UPDATE turfscore_deletion.jobs job
  SET attempt_count = job.attempt_count + 1,
      next_attempt_at = pg_catalog.statement_timestamp() + interval '5 minutes'
  FROM candidate
  WHERE job.id = candidate.id
  RETURNING job.id, job.firebase_uid, job.stage
$$;

REVOKE ALL ON FUNCTION public.lease_account_deletion_job() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lease_account_deletion_job() TO service_role;

COMMIT;
