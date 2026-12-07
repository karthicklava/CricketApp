BEGIN;

-- Allow a verified playing-XI participant to read an in-progress scorecard.
-- This function is used only by SELECT policies and never grants score edits.
CREATE OR REPLACE FUNCTION public.can_read_participant_scorecard(p_match_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  WITH caller AS (
    SELECT pr.id, pr.display_name, pr.phone_normalized AS phone,
      nullif(current_setting('request.jwt.claims', true), '')::jsonb
        ->> 'phone_number' AS verified_phone
    FROM public.profiles pr WHERE pr.id = public.current_profile_id()
  )
  SELECT EXISTS (
    SELECT FROM public.matches m
    JOIN public.match_players mp ON mp.match_id = m.id
    JOIN public.players p ON p.id = mp.player_id
    CROSS JOIN caller c
    WHERE m.id = p_match_id
      AND m.status IN (
        'completed', 'live', 'inProgress', 'inningsBreak', 'inningsReview',
        'matchReview', 'awaitingNextBatter', 'awaitingNextBowler', 'paused',
        'secondInnings', 'secondInningsSetup', 'resultPending'
      )
      AND m.deleted_at IS NULL
      AND mp.is_playing_xi IS TRUE AND mp.deleted_at IS NULL
      AND mp.team_id IN (m.team1_id, m.team2_id)
      AND (
        (p.claimed_by_profile_id = c.id AND (nullif(p.phone_normalized, '') IS NULL
          OR p.phone_normalized = c.verified_phone))
        OR (p.claimed_by_profile_id IS NULL AND p.deleted_at IS NULL
          AND c.phone = c.verified_phone
          AND p.phone_normalized = c.verified_phone
          AND public.historical_player_name_matches(p.display_name, c.display_name)
          AND EXISTS (
            SELECT FROM public.historical_player_links l
            JOIN public.players canonical ON canonical.id = l.canonical_player_id
            WHERE l.historical_player_id = p.id AND l.verified_phone = c.verified_phone
              AND canonical.claimed_by_profile_id = c.id AND canonical.deleted_at IS NULL
          ))
      )
  );
$$;

-- Existing participant SELECT policies on matches, innings, match_players and
-- deliveries call this function. Keep their authenticated-only grants intact.
NOTIFY pgrst, 'reload schema';
COMMIT;
