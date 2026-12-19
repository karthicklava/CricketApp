BEGIN;

-- A recently authenticated phone user may have stopped before creating a
-- TurfScore profile. The trusted worker must still be able to delete that
-- Firebase identity. Serialize requests with profile provisioning using
-- the existing UID-specific advisory lock.
CREATE OR REPLACE FUNCTION public.request_account_deletion_job(p_verified_uid text)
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
  IF FOUND THEN RETURN job_id; END IF;

  IF turfscore_deletion.identity_blocked(p_verified_uid) THEN
    RAISE EXCEPTION 'Identity is pending deletion or already deleted' USING ERRCODE = '42501';
  END IF;

  -- Only the service role can call this RPC. The Edge Function must derive
  -- the UID from a fresh, revocation-checked Firebase phone ID token.
  INSERT INTO turfscore_deletion.jobs(firebase_uid) VALUES (p_verified_uid)
  RETURNING id INTO job_id;
  RETURN job_id;
END;
$$;

REVOKE ALL ON FUNCTION public.request_account_deletion_job(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.request_account_deletion_job(text) TO service_role;

CREATE OR REPLACE FUNCTION turfscore_deletion.guard_profile_write()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  lock_key bigint;
BEGIN
  -- For identity changes acquire both locks in deterministic order.
  FOR lock_key IN
    SELECT DISTINCT pg_catalog.hashtextextended(uid, 0)
    FROM unnest(ARRAY[NEW.firebase_uid,
      CASE WHEN TG_OP = 'UPDATE' THEN OLD.firebase_uid ELSE NULL END]) AS u(uid)
    WHERE uid IS NOT NULL
    ORDER BY 1
  LOOP
    PERFORM pg_catalog.pg_advisory_xact_lock(lock_key);
  END LOOP;

  IF turfscore_deletion.identity_blocked(NEW.firebase_uid)
     OR (TG_OP = 'UPDATE' AND turfscore_deletion.identity_blocked(OLD.firebase_uid)) THEN
    RAISE EXCEPTION 'This account is pending deletion or has been deleted' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION turfscore_deletion.guard_profile_write() FROM PUBLIC, anon, authenticated;

ALTER FUNCTION public.clean_account_deletion_job(uuid)
  RENAME TO clean_account_deletion_with_profile;
REVOKE ALL ON FUNCTION public.clean_account_deletion_with_profile(uuid)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.clean_account_deletion_job(p_job_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  job turfscore_deletion.jobs%ROWTYPE;
BEGIN
  SELECT * INTO job FROM turfscore_deletion.jobs WHERE id = p_job_id FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  IF job.stage <> 'requested' THEN RETURN true; END IF;

  IF EXISTS (SELECT FROM public.profiles WHERE firebase_uid = job.firebase_uid) THEN
    RETURN public.clean_account_deletion_with_profile(p_job_id);
  END IF;

  -- No profile means there is no profile-owned data to clean. Do not match
  -- or mutate other scorers' guest players by phone. The committed job fences
  -- new profile writes; finalize independently verifies profile absence.
  UPDATE turfscore_deletion.jobs SET stage = 'database_cleaned' WHERE id = job.id;
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.clean_account_deletion_job(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.clean_account_deletion_job(uuid) TO service_role;

COMMIT;
