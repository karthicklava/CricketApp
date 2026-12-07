BEGIN;

-- This initial cleanup handles accounts without cricket records. Other jobs
-- stay pending until a cleanup routine can safely anonymize their history.
CREATE FUNCTION public.clean_account_deletion_job(p_job_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  job turfscore_deletion.jobs%ROWTYPE;
  target_profile public.profiles%ROWTYPE;
  canonical_id uuid;
BEGIN
  SELECT * INTO job FROM turfscore_deletion.jobs WHERE id = p_job_id FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  IF job.stage <> 'requested' THEN RETURN true; END IF;

  SELECT * INTO target_profile FROM public.profiles
  WHERE firebase_uid = job.firebase_uid FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Account deletion profile missing' USING ERRCODE = '55000';
  END IF;

  SELECT id INTO canonical_id FROM public.players
  WHERE claimed_by_profile_id = target_profile.id AND deleted_at IS NULL FOR UPDATE;

  IF EXISTS (
    SELECT FROM public.players p
    WHERE p.id IS DISTINCT FROM canonical_id AND (
      p.created_by_profile_id = target_profile.id
      OR p.claimed_by_profile_id = target_profile.id
      OR p.phone_normalized = target_profile.phone_normalized
    )
  ) OR EXISTS (
    SELECT FROM public.teams
    WHERE owner_profile_id = target_profile.id OR default_captain_id = canonical_id
  ) OR EXISTS (
    SELECT FROM public.matches
    WHERE created_by_profile_id = target_profile.id OR canonical_id IN (
      team_a_captain_id, team_b_captain_id, team_a_wicketkeeper_id, team_b_wicketkeeper_id
    )
  ) OR EXISTS (
    SELECT FROM public.team_players WHERE player_id = canonical_id
  ) OR EXISTS (
    SELECT FROM public.match_players WHERE player_id = canonical_id
  ) OR EXISTS (
    SELECT FROM public.innings
    WHERE canonical_id IN (opening_striker_id, opening_non_striker_id, opening_bowler_id)
  ) OR EXISTS (
    SELECT FROM public.deliveries
    WHERE canonical_id IN (striker_id, non_striker_id, bowler_id, dismissed_player_id, fielder_id)
  ) OR EXISTS (
    SELECT FROM public.historical_player_links
    WHERE verified_phone = target_profile.phone_normalized
       OR canonical_id IN (canonical_player_id, historical_player_id)
  ) THEN
    RAISE EXCEPTION 'Account has cricket history requiring reconciliation' USING ERRCODE = '55000';
  END IF;

  DELETE FROM public.players WHERE id = canonical_id;
  DELETE FROM public.profiles WHERE id = target_profile.id;
  UPDATE turfscore_deletion.jobs SET stage = 'database_cleaned' WHERE id = job.id;
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.clean_account_deletion_job(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.clean_account_deletion_job(uuid) TO service_role;

COMMIT;
