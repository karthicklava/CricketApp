BEGIN;

CREATE OR REPLACE FUNCTION public.get_guest_player_profile_setup_rpc()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  WITH caller AS (
    SELECT public.current_profile_id() AS profile_id,
      nullif(current_setting('request.jwt.claims', true), '')::jsonb
        ->> 'phone_number' AS phone
    WHERE nullif(public.current_firebase_uid(), '') IS NOT NULL
  ), candidates AS MATERIALIZED (
    SELECT p.display_name, p.role, p.batting_style, p.bowling_style,
      m.ended_at, m.id AS match_id, p.id AS player_id
    FROM caller
    JOIN public.players p ON p.phone_normalized = caller.phone
    JOIN public.match_players mp ON mp.player_id = p.id
    JOIN public.matches m ON m.id = mp.match_id
    WHERE caller.phone ~ '^[+][1-9][0-9]{7,14}$'
      AND (p.claimed_by_profile_id IS NULL OR p.claimed_by_profile_id = caller.profile_id)
      AND p.deleted_at IS NULL AND mp.deleted_at IS NULL AND m.deleted_at IS NULL
      AND m.status = 'completed' AND mp.is_playing_xi IS TRUE
      AND mp.team_id IN (m.team1_id, m.team2_id)
      AND public.historical_player_name_key(p.display_name)
        NOT IN ('', 'player', 'guest scorer', 'guest user', 'turfscore player')
  )
  SELECT jsonb_build_object(
    'name', trim(display_name), 'role', role,
    'batting_style', batting_style, 'bowling_style', bowling_style
  )
  FROM candidates
  WHERE (SELECT count(DISTINCT public.historical_player_name_key(display_name))
    FROM candidates) = 1
  ORDER BY ended_at DESC NULLS LAST, match_id, player_id
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.complete_player_profile_setup_rpc(
  p_name text, p_role text, p_batting_style text, p_bowling_style text
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_guest jsonb;
  v_result jsonb;
  v_profile_id uuid;
  v_player_id uuid;
BEGIN
  IF nullif(public.current_firebase_uid(), '') IS NULL THEN
    RAISE EXCEPTION 'Authenticated account required' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(public.current_firebase_uid(), 0));
  IF EXISTS (
    SELECT 1 FROM public.profiles
    WHERE firebase_uid = public.current_firebase_uid() AND deleted_at IS NULL
      AND lower(trim(display_name)) NOT IN ('', 'player', 'guest scorer', 'guest user', 'turfscore player')
  ) THEN
    RAISE EXCEPTION 'Profile already set up' USING ERRCODE = '22000';
  END IF;
  IF p_role IS NULL OR p_role NOT IN ('batter', 'bowler', 'allRounder', 'wicketKeeper')
    OR p_batting_style IS NULL OR p_batting_style NOT IN ('rightHand', 'leftHand')
    OR p_bowling_style IS NULL OR p_bowling_style NOT IN ('rightArmFast', 'rightArmSpin', 'leftArmFast', 'leftArmSpin') THEN
    RAISE EXCEPTION 'Invalid playing details' USING ERRCODE = '22023';
  END IF;

  v_guest := public.get_guest_player_profile_setup_rpc();
  v_result := public.bootstrap_user_profile_rpc(coalesce(v_guest ->> 'name', p_name));
  v_profile_id := (v_result ->> 'profile_id')::uuid;
  v_player_id := (v_result ->> 'player_id')::uuid;

  UPDATE public.players
  SET role = p_role, batting_style = p_batting_style, bowling_style = p_bowling_style,
      updated_at = now()
  WHERE id = v_player_id AND claimed_by_profile_id = v_profile_id;

  PERFORM public.claim_player_identity_rpc();
  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_guest_player_profile_setup_rpc() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.complete_player_profile_setup_rpc(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_guest_player_profile_setup_rpc() TO authenticated;
GRANT EXECUTE ON FUNCTION public.complete_player_profile_setup_rpc(text, text, text, text) TO authenticated;

COMMIT;
