BEGIN;

-- Pending jobs block the identity immediately. A short-lived UID fingerprint
-- bridges the expiry of already-issued Firebase tokens after Firebase deletion.
-- Keep this table internal and purge expired rows with the deletion worker.
CREATE TABLE turfscore_deletion.revoked_identities (
  uid_digest bytea PRIMARY KEY,
  expires_at timestamptz NOT NULL
);
ALTER TABLE turfscore_deletion.revoked_identities ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON turfscore_deletion.revoked_identities FROM PUBLIC, anon, authenticated;

CREATE FUNCTION turfscore_deletion.identity_blocked(p_uid text)
RETURNS boolean
LANGUAGE sql STABLE STRICT SECURITY DEFINER SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT FROM turfscore_deletion.jobs WHERE firebase_uid = p_uid
  ) OR EXISTS (
    SELECT FROM turfscore_deletion.revoked_identities
    WHERE uid_digest = pg_catalog.sha256(pg_catalog.convert_to(p_uid, 'UTF8'))
      AND expires_at > pg_catalog.statement_timestamp()
  )
$$;
REVOKE ALL ON FUNCTION turfscore_deletion.identity_blocked(text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.current_firebase_uid()
RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  claims jsonb := nullif(current_setting('request.jwt.claims', true), '')::jsonb;
  uid text := nullif(coalesce(claims->>'sub', claims->>'user_id'), '');
BEGIN
  IF turfscore_deletion.identity_blocked(uid) THEN
    RETURN NULL;
  END IF;
  RETURN uid;
END;
$$;

CREATE FUNCTION turfscore_deletion.guard_profile_write()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF turfscore_deletion.identity_blocked(NEW.firebase_uid)
     OR (TG_OP = 'UPDATE' AND turfscore_deletion.identity_blocked(OLD.firebase_uid)) THEN
    RAISE EXCEPTION 'This account is pending deletion or has been deleted' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION turfscore_deletion.guard_profile_write() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER guard_deleted_profile_identity
BEFORE INSERT OR UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION turfscore_deletion.guard_profile_write();

COMMIT;
