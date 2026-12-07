BEGIN;

-- Called within account cleanup after assessing other identifying records,
-- including team metadata, participant aliases and notification payloads.
CREATE FUNCTION turfscore_deletion.archive_owned_shared_scorecard(
  p_match_id uuid, p_deleting_profile_id uuid
)
RETURNS boolean
LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  PERFORM 1 FROM public.matches
  WHERE id = p_match_id AND created_by_profile_id = p_deleting_profile_id
  FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;

  IF NOT EXISTS (
    SELECT FROM turfscore_deletion.owned_match_dispositions(p_deleting_profile_id)
    WHERE match_id = p_match_id AND disposition = 'archive'
  ) THEN RETURN false; END IF;

  UPDATE public.deliveries SET scorer_device_id = NULL WHERE match_id = p_match_id;
  UPDATE public.matches
  SET created_by_profile_id = NULL,
      match_name = 'Shared cricket match',
      venue_name = NULL,
      result_text = NULL,
      end_reason_text = NULL,
      end_note = NULL,
      team_a_captain_id = NULL,
      team_b_captain_id = NULL,
      team_a_wicketkeeper_id = NULL,
      team_b_wicketkeeper_id = NULL
  WHERE id = p_match_id;

  INSERT INTO turfscore_deletion.archived_matches(match_id) VALUES (p_match_id);
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION turfscore_deletion.archive_owned_shared_scorecard(uuid, uuid)
  FROM PUBLIC, anon, authenticated;

COMMIT;
