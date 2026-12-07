BEGIN;

-- Preserve the app RPC contract for refreshing already verified aliases.
-- A future participation verification flow must establish new links server-side.
CREATE OR REPLACE FUNCTION public.claim_player_identity_rpc(p_phone_normalized text DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  WITH caller AS (
    SELECT pr.id, p.id AS player_id, pr.phone_normalized AS phone
    FROM public.profiles pr
    JOIN public.players p ON p.claimed_by_profile_id = pr.id AND p.deleted_at IS NULL
    WHERE pr.id = public.current_profile_id()
      AND pr.phone_normalized =
        nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'phone_number'
  )
  SELECT coalesce((
    SELECT jsonb_build_object(
      'success', true, 'profile_id', c.id, 'canonical_player_id', c.player_id,
      'claimed_count', 0,
      'historical_player_ids', coalesce((
        SELECT jsonb_agg(l.historical_player_id ORDER BY l.historical_player_id)
        FROM public.historical_player_links l
        JOIN public.players p ON p.id = l.historical_player_id
        WHERE l.canonical_player_id = c.player_id AND l.verified_phone = c.phone
          AND p.phone_normalized = c.phone AND p.deleted_at IS NULL
          AND p.claimed_by_profile_id IS NULL
      ), '[]'::jsonb)
    ) FROM caller c
  ), jsonb_build_object('success', false, 'claimed_count', 0, 'historical_player_ids', '[]'::jsonb));
$$;

-- Onboarding must also avoid disclosing a prior player's details by phone.
CREATE OR REPLACE FUNCTION public.get_guest_player_profile_setup_rpc()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT NULL::jsonb;
$$;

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
              AND EXISTS (
                SELECT FROM public.historical_player_links l
                JOIN public.players canonical ON canonical.id = l.canonical_player_id
                WHERE l.historical_player_id = p.id AND l.verified_phone = caller.verified_phone
                  AND canonical.claimed_by_profile_id = caller.profile_id
                  AND canonical.deleted_at IS NULL
              )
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

COMMIT;
