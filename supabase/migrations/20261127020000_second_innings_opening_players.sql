BEGIN;

CREATE OR REPLACE FUNCTION public.save_innings_opening_players_rpc(p_setup jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_match uuid := (p_setup->>'match_id')::uuid;
  v_innings uuid := (p_setup->>'innings_id')::uuid;
  v_number int := coalesce((p_setup->>'innings_number')::int, 1);
  v_previous uuid;
  v_previous_events jsonb;
  v_batting uuid := (p_setup->>'batting_team_id')::uuid;
  v_bowling uuid := (p_setup->>'bowling_team_id')::uuid;
  v_striker uuid := (p_setup->>'opening_striker_id')::uuid;
  v_non_striker uuid := (p_setup->>'opening_non_striker_id')::uuid;
  v_bowler uuid := (p_setup->>'opening_bowler_id')::uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(v_match::text, 1));
  IF NOT EXISTS (
    SELECT 1 FROM public.matches m WHERE m.id = v_match
      AND m.status = 'live' AND m.deleted_at IS NULL
      AND m.created_by_profile_id = public.current_profile_id()
      AND ((m.team1_id = v_batting AND m.team2_id = v_bowling)
        OR (m.team2_id = v_batting AND m.team1_id = v_bowling))
  ) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Live match is unavailable';
  END IF;

  IF v_number NOT IN (1, 2) OR v_innings IS NULL
     OR v_striker IS NULL OR v_non_striker IS NULL
     OR v_bowler IS NULL OR v_striker = v_non_striker THEN
    RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'Invalid opening players';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.innings i WHERE i.match_id = v_match
      AND i.innings_number = v_number
      AND (i.id <> v_innings OR i.deleted_at IS NOT NULL)
  ) THEN
    RAISE EXCEPTION USING ERRCODE = '22000', MESSAGE = 'Opening innings mismatch';
  END IF;

  IF EXISTS (SELECT 1 FROM public.deliveries
      WHERE match_id = v_match AND innings_id::text = v_innings::text) THEN
    RETURN;
  END IF;

  IF v_number = 1 AND (
    EXISTS (SELECT 1 FROM public.deliveries WHERE match_id = v_match) OR
    EXISTS (SELECT 1 FROM public.delivery_tombstones WHERE match_id = v_match)
  ) THEN
    RETURN;
  END IF;

  IF v_number = 2 THEN
    SELECT id INTO v_previous FROM public.innings
    WHERE match_id = v_match AND innings_number = 1 AND deleted_at IS NULL
      AND batting_team_id = v_bowling AND bowling_team_id = v_batting;
    IF NOT FOUND THEN
      RAISE EXCEPTION USING ERRCODE = '40001', MESSAGE = 'First innings has not synced';
    END IF;
    SELECT coalesce(jsonb_agg(id ORDER BY event_sequence, id), '[]'::jsonb)
      INTO v_previous_events FROM public.deliveries
    WHERE match_id = v_match AND innings_id::text = v_previous::text
      AND deleted_at IS NULL;
    IF v_previous_events IS DISTINCT FROM p_setup->'previous_delivery_ids' THEN
      RAISE EXCEPTION USING ERRCODE = '40001', MESSAGE = 'First innings deliveries changed or have not synced';
    END IF;
  END IF;

  IF EXISTS (
    SELECT 1 FROM (VALUES (v_striker, v_batting), (v_non_striker, v_batting),
                          (v_bowler, v_bowling)) AS opening(player_id, team_id)
    WHERE NOT EXISTS (SELECT 1 FROM public.match_players mp
      WHERE mp.match_id = v_match AND mp.player_id = opening.player_id
        AND mp.team_id = opening.team_id AND mp.is_playing_xi
        AND mp.deleted_at IS NULL)
  ) THEN
    RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'Opening players must belong to the match squads';
  END IF;

  INSERT INTO public.innings (id,match_id,innings_number,batting_team_id,bowling_team_id,
      opening_striker_id,opening_non_striker_id,opening_bowler_id)
  VALUES (v_innings,v_match,v_number,v_batting,v_bowling,v_striker,v_non_striker,v_bowler)
  ON CONFLICT (id) DO UPDATE SET
      opening_striker_id = EXCLUDED.opening_striker_id,
      opening_non_striker_id = EXCLUDED.opening_non_striker_id,
      opening_bowler_id = EXCLUDED.opening_bowler_id
  WHERE innings.match_id = v_match AND innings.innings_number = v_number
    AND innings.status = 'in_progress' AND innings.deleted_at IS NULL
    AND innings.batting_team_id = v_batting AND innings.bowling_team_id = v_bowling
    AND innings.total_runs = 0 AND innings.total_wickets = 0 AND innings.total_overs = 0
    AND innings.opening_striker_id IS NULL AND innings.opening_non_striker_id IS NULL
    AND innings.opening_bowler_id IS NULL;

  IF v_number = 2 AND EXISTS (
    SELECT 1 FROM public.innings WHERE id = v_innings
      AND match_id = v_match AND innings_number = 2 AND status = 'in_progress'
      AND deleted_at IS NULL AND opening_striker_id = v_striker
      AND opening_non_striker_id = v_non_striker AND opening_bowler_id = v_bowler
  ) THEN
    UPDATE public.innings SET status = 'completed'
    WHERE id = v_previous AND status <> 'completed';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.save_innings_opening_players_rpc(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_innings_opening_players_rpc(jsonb) TO authenticated;

COMMIT;
