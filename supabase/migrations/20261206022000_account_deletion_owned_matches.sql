BEGIN;

-- Keep the existing no-history path. The shared-match path below supports
-- scorer-owned matches using teams owned by other accounts.
ALTER FUNCTION public.clean_account_deletion_job(uuid) RENAME TO clean_account_without_history;
REVOKE ALL ON FUNCTION public.clean_account_without_history(uuid) FROM service_role;

CREATE FUNCTION public.clean_account_deletion_job(p_job_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  job turfscore_deletion.jobs%ROWTYPE;
  account public.profiles%ROWTYPE;
  canonical_id uuid;
  match_record record;
  owned_team record;
BEGIN
  SELECT * INTO job FROM turfscore_deletion.jobs WHERE id = p_job_id FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  IF job.stage <> 'requested' THEN RETURN true; END IF;

  SELECT * INTO account FROM public.profiles WHERE firebase_uid = job.firebase_uid FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Account deletion profile missing' USING ERRCODE = '55000';
  END IF;

  SELECT id INTO canonical_id FROM public.players
  WHERE claimed_by_profile_id = account.id AND deleted_at IS NULL FOR UPDATE;

  -- Ambiguous phone matches must remain unresolved.
  IF EXISTS (
      SELECT FROM public.players p WHERE p.id IS DISTINCT FROM canonical_id AND (
        p.created_by_profile_id = account.id OR p.claimed_by_profile_id = account.id
        OR (p.phone_normalized = account.phone_normalized AND NOT EXISTS (
          SELECT FROM public.historical_player_links l
          WHERE l.historical_player_id = p.id AND l.canonical_player_id = canonical_id
            AND l.verified_phone = account.phone_normalized AND p.claimed_by_profile_id IS NULL
        ))
      )
    ) THEN
    RAISE EXCEPTION 'Account has team or player records requiring reconciliation' USING ERRCODE = '55000';
  END IF;

  UPDATE public.notifications n
  SET title = 'TurfScore update',
      body = 'A player record in this notification was removed.',
      data = '{}'::jsonb
  WHERE n.recipient_profile_id <> account.id
    AND (
      (account.phone_normalized IS NOT NULL AND (
        n.title LIKE '%' || account.phone_normalized || '%'
        OR n.body LIKE '%' || account.phone_normalized || '%'
        OR n.data::text LIKE '%' || account.phone_normalized || '%'
      ))
      OR (canonical_id IS NOT NULL AND EXISTS (
        SELECT FROM public.players p
        WHERE p.id = canonical_id AND nullif(p.display_name, '') IS NOT NULL
          AND (
            n.title LIKE '%' || p.display_name || '%'
            OR n.body LIKE '%' || p.display_name || '%'
            OR n.data::text LIKE '%' || p.display_name || '%'
          )
      ))
    );

  FOR owned_team IN
    SELECT id FROM public.teams WHERE owner_profile_id = account.id FOR UPDATE
  LOOP
    DELETE FROM public.team_players WHERE team_id = owned_team.id;
    UPDATE public.teams
    SET owner_profile_id = NULL, name = 'Archived team', short_name = 'Archived',
        city = NULL, logo_url = NULL, color = NULL, default_captain_id = NULL
    WHERE id = owned_team.id;
  END LOOP;

  FOR match_record IN
    SELECT * FROM turfscore_deletion.owned_match_dispositions(account.id) ORDER BY match_id
  LOOP
    DELETE FROM public.notifications
    WHERE reference_type = 'match' AND reference_id = match_record.match_id::text;
    IF match_record.disposition = 'archive' THEN
      IF NOT turfscore_deletion.archive_owned_shared_scorecard(match_record.match_id, account.id) THEN
        RAISE EXCEPTION 'Shared match could not be archived' USING ERRCODE = '55000';
      END IF;
    ELSE
      DELETE FROM public.matches WHERE id = match_record.match_id AND created_by_profile_id = account.id;
    END IF;
  END LOOP;

  IF canonical_id IS NOT NULL THEN
    IF EXISTS (SELECT FROM public.team_players WHERE player_id = canonical_id)
       OR EXISTS (SELECT FROM public.match_players WHERE player_id = canonical_id)
       OR EXISTS (SELECT FROM public.deliveries WHERE canonical_id IN (
         striker_id, non_striker_id, bowler_id, dismissed_player_id, fielder_id
       ))
       OR EXISTS (SELECT FROM public.innings WHERE canonical_id IN (
         opening_striker_id, opening_non_striker_id, opening_bowler_id
       ))
       OR EXISTS (SELECT FROM public.teams WHERE default_captain_id = canonical_id)
       OR EXISTS (SELECT FROM public.matches WHERE canonical_id IN (
         team_a_captain_id, team_b_captain_id, team_a_wicketkeeper_id, team_b_wicketkeeper_id
       ))
       OR EXISTS (SELECT FROM public.historical_player_links WHERE canonical_id IN (
         canonical_player_id, historical_player_id
       )) THEN
      PERFORM turfscore_deletion.anonymize_retained_player(canonical_id, account.id);
    ELSE
      DELETE FROM public.players WHERE id = canonical_id;
    END IF;
  END IF;
  DELETE FROM public.profiles WHERE id = account.id;
  UPDATE turfscore_deletion.jobs SET stage = 'database_cleaned' WHERE id = job.id;
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.clean_account_deletion_job(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.clean_account_deletion_job(uuid) TO service_role;

COMMIT;
