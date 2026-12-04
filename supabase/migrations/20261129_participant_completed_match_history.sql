BEGIN;

-- Retain the RPC signature for older clients, but derive claim identity from
-- the verified Firebase token. A caller-supplied phone cannot grant access.
CREATE OR REPLACE FUNCTION public.claim_player_identity_rpc(p_phone_normalized text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_profile_id uuid := public.current_profile_id();
  v_phone text := nullif(current_setting('request.jwt.claims', true), '')::jsonb
    ->> 'phone_number';
  v_claimed_count integer;
BEGIN
  IF v_profile_id IS NULL OR v_phone IS NULL OR v_phone !~ '^[+][1-9][0-9]{7,14}$' THEN
    RETURN jsonb_build_object('success', false, 'claimed_count', 0,
      'reason', 'No verified phone associated with caller profile');
  END IF;

  PERFORM set_config('turfscore.internal_claim_active', 'true', true);
  UPDATE public.players SET claimed_by_profile_id = v_profile_id, updated_at = now()
  WHERE phone_normalized = v_phone
    AND claimed_by_profile_id IS NULL AND deleted_at IS NULL;
  GET DIAGNOSTICS v_claimed_count = ROW_COUNT;
  PERFORM set_config('turfscore.internal_claim_active', 'false', true);
  RETURN jsonb_build_object('success', true, 'profile_id', v_profile_id,
    'phone_normalized', v_phone, 'claimed_count', v_claimed_count);
END;
$$;

-- The scorer retains write access. Participants may read finished scorecards
-- through their claimed player or an unclaimed player with their verified phone.
CREATE OR REPLACE FUNCTION public.can_read_participant_scorecard(p_match_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  WITH caller AS (
    SELECT public.current_profile_id() AS profile_id,
      nullif(current_setting('request.jwt.claims', true), '')::jsonb
        ->> 'phone_number' AS verified_phone
  )
  SELECT EXISTS (
    SELECT 1
    FROM public.matches AS m
    JOIN public.match_players AS mp ON mp.match_id = m.id
    JOIN public.players AS p ON p.id = mp.player_id
    CROSS JOIN caller
    WHERE m.id = p_match_id
      AND m.status = 'completed' AND m.deleted_at IS NULL
      AND mp.is_playing_xi IS TRUE AND mp.deleted_at IS NULL
      AND mp.team_id IN (m.team1_id, m.team2_id)
      AND caller.profile_id IS NOT NULL
      AND (
        (
          p.claimed_by_profile_id = caller.profile_id
          AND (nullif(p.phone_normalized, '') IS NULL
            OR p.phone_normalized = caller.verified_phone)
        )
        OR (
          p.claimed_by_profile_id IS NULL AND p.deleted_at IS NULL
          AND caller.verified_phone ~ '^[+][1-9][0-9]{7,14}$'
          AND p.phone_normalized = caller.verified_phone
        )
      )
  );
$$;

REVOKE ALL ON FUNCTION public.can_read_participant_scorecard(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_read_participant_scorecard(uuid) TO authenticated;

DROP POLICY IF EXISTS participant_completed_match_read ON public.matches;
CREATE POLICY participant_completed_match_read ON public.matches FOR SELECT TO authenticated
  USING (public.can_read_participant_scorecard(id));

DROP POLICY IF EXISTS participant_completed_match_read ON public.innings;
CREATE POLICY participant_completed_match_read ON public.innings FOR SELECT TO authenticated
  USING (deleted_at IS NULL AND public.can_read_participant_scorecard(match_id));

DROP POLICY IF EXISTS participant_completed_match_read ON public.match_players;
CREATE POLICY participant_completed_match_read ON public.match_players FOR SELECT TO authenticated
  USING (is_playing_xi IS TRUE AND deleted_at IS NULL AND public.can_read_participant_scorecard(match_id));

DROP POLICY IF EXISTS participant_completed_match_read ON public.deliveries;
CREATE POLICY participant_completed_match_read ON public.deliveries FOR SELECT TO authenticated
  USING (public.can_read_participant_scorecard(match_id));

-- Resolve scorecard names without opening access to the teams or players tables.
CREATE OR REPLACE FUNCTION public.get_participant_scorecard_directory_rpc(p_match_ids uuid[])
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  WITH caller AS (
    SELECT public.current_profile_id() AS profile_id,
      nullif(current_setting('request.jwt.claims', true), '')::jsonb
        ->> 'phone_number' AS verified_phone
  ), shared AS MATERIALIZED (
    SELECT m.id, m.team1_id, m.team2_id
    FROM public.matches AS m CROSS JOIN caller
    WHERE m.id = ANY (p_match_ids)
      AND m.created_by_profile_id IS DISTINCT FROM caller.profile_id
      AND public.can_read_participant_scorecard(m.id)
  ), scorecard_players AS (
    SELECT DISTINCT mp.player_id
    FROM public.match_players AS mp JOIN shared AS m ON m.id = mp.match_id
    WHERE mp.is_playing_xi IS TRUE AND mp.deleted_at IS NULL
      AND mp.team_id IN (m.team1_id, m.team2_id)
  )
  SELECT jsonb_build_object(
    'teams', coalesce((
      SELECT jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'short_name', t.short_name))
      FROM public.teams AS t
      WHERE t.id IN (SELECT team1_id FROM shared UNION SELECT team2_id FROM shared)
    ), '[]'::jsonb),
    'players', coalesce((
      SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', p.id,
        'display_name', p.display_name,
        'phone_normalized', CASE
          WHEN caller.verified_phone ~ '^[+][1-9][0-9]{7,14}$'
            AND (p.claimed_by_profile_id = caller.profile_id OR (
              p.claimed_by_profile_id IS NULL AND p.deleted_at IS NULL
              AND p.phone_normalized = caller.verified_phone
            )) THEN caller.verified_phone
        END
      )))
      FROM public.players AS p
      JOIN scorecard_players AS sp ON sp.player_id = p.id
      CROSS JOIN caller
    ), '[]'::jsonb)
  );
$$;

REVOKE ALL ON FUNCTION public.get_participant_scorecard_directory_rpc(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_participant_scorecard_directory_rpc(uuid[]) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
