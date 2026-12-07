BEGIN;

CREATE FUNCTION public.purge_expired_account_deletion_markers()
RETURNS integer
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
  WITH removed AS (
    DELETE FROM turfscore_deletion.revoked_identities
    WHERE expires_at <= pg_catalog.statement_timestamp()
    RETURNING 1
  )
  SELECT count(*)::integer FROM removed
$$;

REVOKE ALL ON FUNCTION public.purge_expired_account_deletion_markers()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.purge_expired_account_deletion_markers()
  TO service_role;

COMMIT;
