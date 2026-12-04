BEGIN;

-- The verified Firebase phone identifies the account. A guest name is a
-- historical label and can differ from the registered name.
-- Existing claims and links retain their owners. Profile prefill still
-- requires an unambiguous historical name.

CREATE OR REPLACE FUNCTION public.claim_player_identity_rpc(p_phone_normalized text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_profile uuid := public.current_profile_id();
  v_phone text := nullif(current_setting('request.jwt.claims', true), '')::jsonb
    ->> 'phone_number';
  v_canonical uuid;
  v_name text;
  v_count integer;
BEGIN
  SELECT p.id, pr.display_name INTO v_canonical, v_name
  FROM public.profiles pr LEFT JOIN public.players p
    ON p.claimed_by_profile_id = pr.id AND p.deleted_at IS NULL
  WHERE pr.id = v_profile AND pr.phone_normalized = v_phone
    AND v_phone ~ '^[+][1-9][0-9]{7,14}$';
  IF v_name IS NULL OR public.historical_player_name_key(v_name) IN
      ('', 'player', 'guest scorer', 'guest user', 'turfscore player') THEN
    RETURN jsonb_build_object('success', false, 'claimed_count', 0,
      'historical_player_ids', '[]'::jsonb);
  END IF;
  IF v_canonical IS NULL THEN
    v_canonical := (public.bootstrap_user_profile_rpc(NULL)->>'player_id')::uuid;
  END IF;

  IF v_canonical IS NULL THEN
    RETURN jsonb_build_object('success', false, 'claimed_count', 0,
      'historical_player_ids', '[]'::jsonb);
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_phone, 4));

  WITH candidates AS MATERIALIZED (
    SELECT p.id
    FROM public.players p
    WHERE p.phone_normalized = v_phone AND p.claimed_by_profile_id IS NULL
      AND p.deleted_at IS NULL AND EXISTS (
        SELECT FROM public.match_players mp JOIN public.matches m ON m.id = mp.match_id
        WHERE mp.player_id = p.id AND mp.is_playing_xi AND mp.deleted_at IS NULL
          AND m.status = 'completed' AND m.deleted_at IS NULL
          AND mp.team_id IN (m.team1_id, m.team2_id)
      )
  ), inserted AS (
    INSERT INTO public.historical_player_links(historical_player_id, canonical_player_id, verified_phone)
    SELECT c.id, v_canonical, v_phone FROM candidates c
    ON CONFLICT (historical_player_id) DO NOTHING
    RETURNING historical_player_id
  )
  SELECT count(*) INTO v_count FROM inserted;

  RETURN jsonb_build_object(
    'success', true, 'profile_id', v_profile, 'canonical_player_id', v_canonical,
    'claimed_count', v_count,
    'historical_player_ids', coalesce((
      SELECT jsonb_agg(l.historical_player_id ORDER BY l.historical_player_id)
      FROM public.historical_player_links l
      JOIN public.players p ON p.id = l.historical_player_id
      WHERE l.canonical_player_id = v_canonical AND l.verified_phone = v_phone
        AND p.deleted_at IS NULL AND p.claimed_by_profile_id IS NULL
        AND p.phone_normalized = v_phone
    ), '[]'::jsonb),
    'unresolved_count', (
      SELECT count(*) FROM public.players p
      WHERE p.phone_normalized = v_phone AND p.id <> v_canonical
        AND p.deleted_at IS NULL
        AND EXISTS (
          SELECT FROM public.match_players mp JOIN public.matches m ON m.id = mp.match_id
          WHERE mp.player_id = p.id AND mp.is_playing_xi AND mp.deleted_at IS NULL
            AND m.status = 'completed' AND m.deleted_at IS NULL
            AND mp.team_id IN (m.team1_id, m.team2_id)
        )
        AND NOT EXISTS (
          SELECT FROM public.historical_player_links l
          WHERE l.historical_player_id = p.id AND l.canonical_player_id = v_canonical
            AND l.verified_phone = v_phone AND p.claimed_by_profile_id IS NULL
        )
    )
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.can_read_participant_scorecard(p_match_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  WITH caller AS (
    SELECT pr.id, pr.phone_normalized AS phone,
      nullif(current_setting('request.jwt.claims', true), '')::jsonb
        ->> 'phone_number' AS verified_phone
    FROM public.profiles pr WHERE pr.id = public.current_profile_id()
  )
  SELECT EXISTS (
    SELECT FROM public.matches m
    JOIN public.match_players mp ON mp.match_id = m.id
    JOIN public.players p ON p.id = mp.player_id
    CROSS JOIN caller c
    WHERE m.id = p_match_id AND m.status = 'completed' AND m.deleted_at IS NULL
      AND mp.is_playing_xi AND mp.deleted_at IS NULL AND mp.team_id IN (m.team1_id, m.team2_id)
      AND (
        (p.claimed_by_profile_id = c.id AND (nullif(p.phone_normalized, '') IS NULL
          OR p.phone_normalized = c.verified_phone))
        OR (p.claimed_by_profile_id IS NULL AND p.deleted_at IS NULL
          AND c.phone = c.verified_phone AND p.phone_normalized = c.verified_phone
          AND EXISTS (
            SELECT FROM public.historical_player_links l
            JOIN public.players canonical ON canonical.id = l.canonical_player_id
            WHERE l.historical_player_id = p.id AND l.verified_phone = c.verified_phone
              AND canonical.claimed_by_profile_id = c.id AND canonical.deleted_at IS NULL
          ))
      )
  );
$$;

NOTIFY pgrst, 'reload schema';
COMMIT;
