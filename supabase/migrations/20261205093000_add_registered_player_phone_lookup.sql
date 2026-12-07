BEGIN;

-- Expose only a profile-backed player for an exact, normalized phone lookup.
CREATE OR REPLACE FUNCTION public.find_registered_player_by_phone_rpc(p_phone_normalized text)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_player jsonb;
BEGIN
  IF public.current_profile_id() IS NULL THEN
    RAISE EXCEPTION 'A signed-in profile is required' USING ERRCODE = '42501';
  END IF;
  IF p_phone_normalized IS NULL OR p_phone_normalized !~ '^[+][1-9][0-9]{7,14}$' THEN
    RETURN jsonb_build_object('found', false);
  END IF;

  SELECT jsonb_build_object(
    'found', true,
    'player_id', p.id,
    'display_name', pr.display_name,
    'role', p.role,
    'batting_style', p.batting_style,
    'bowling_style', p.bowling_style,
    'jersey_number', p.jersey_number,
    'phone', pr.phone_normalized
  ) INTO v_player
  FROM public.profiles pr
  JOIN public.players p ON p.claimed_by_profile_id = pr.id
  WHERE pr.phone_normalized = p_phone_normalized
    AND pr.deleted_at IS NULL AND p.deleted_at IS NULL
    AND public.historical_player_name_key(pr.display_name) NOT IN
      ('', 'player', 'guest scorer', 'guest user', 'turfscore player');

  RETURN coalesce(v_player, jsonb_build_object('found', false));
END;
$$;

REVOKE ALL ON FUNCTION public.find_registered_player_by_phone_rpc(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.find_registered_player_by_phone_rpc(text) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
