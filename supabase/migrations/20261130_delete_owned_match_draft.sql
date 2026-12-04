BEGIN;

CREATE OR REPLACE FUNCTION public.delete_owned_match_draft_rpc(
  p_match_id uuid, p_deleted_at timestamptz
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_profile_id uuid := public.current_profile_id();
BEGIN
  IF v_profile_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Authenticated scorer required';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_match_id::text, 1));
  UPDATE public.matches
     SET deleted_at = coalesce(p_deleted_at, now()), updated_at = now()
   WHERE id = p_match_id
     AND created_by_profile_id = v_profile_id
     AND status IN ('draft', 'setupInProgress')
     AND deleted_at IS NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_owned_match_draft_rpc(uuid, timestamptz)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_owned_match_draft_rpc(uuid, timestamptz)
  TO authenticated;

COMMIT;
