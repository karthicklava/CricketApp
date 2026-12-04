BEGIN;

CREATE OR REPLACE FUNCTION public.end_scoring_match_rpc(p_end jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid := (p_end->>'match_id')::uuid;
  v_status text := p_end->>'status';
  v_ended_manually boolean := coalesce((p_end->>'ended_manually')::boolean, true);
  v_ended_at timestamptz := (p_end->>'ended_at')::timestamptz;
  v_match public.matches%ROWTYPE;
  v_events jsonb;
BEGIN
  IF v_id IS NULL OR v_ended_at IS NULL OR v_status IS NULL
     OR v_status NOT IN ('completed','abandoned','noResult','cancelled')
     OR (NOT v_ended_manually AND v_status <> 'completed')
     OR jsonb_typeof(p_end->'delivery_ids') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'Invalid match end';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_id::text, 1));
  SELECT * INTO v_match FROM public.matches
  WHERE id = v_id AND created_by_profile_id = public.current_profile_id()
    AND deleted_at IS NULL
  FOR NO KEY UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Match is unavailable';
  END IF;

  IF coalesce(v_match.ended_manually, false) = v_ended_manually
     AND v_match.ended_at = v_ended_at
     AND v_match.status = v_status THEN
    RETURN;
  END IF;
  IF v_match.status NOT IN ('live','inningsReview','inningsBreak','matchReview',
                             'inProgress','paused','secondInnings','secondInningsSetup',
                             'awaitingNextBatter','awaitingNextBowler','resultPending')
  THEN
    RAISE EXCEPTION USING ERRCODE = '22000', MESSAGE = 'Match is no longer active';
  END IF;

  SELECT coalesce(jsonb_agg(id ORDER BY event_sequence, id), '[]'::jsonb)
    INTO v_events FROM public.deliveries
  WHERE match_id = v_id AND deleted_at IS NULL;
  IF v_events IS DISTINCT FROM p_end->'delivery_ids' THEN
    RAISE EXCEPTION USING ERRCODE = '40001', MESSAGE = 'Match deliveries changed or have not synced';
  END IF;

  IF NOT v_ended_manually THEN
    UPDATE public.innings SET status = 'completed'
    WHERE match_id = v_id AND deleted_at IS NULL
      AND status IS DISTINCT FROM 'completed';
  END IF;

  UPDATE public.matches SET
    status = v_status,
    ended_manually = v_ended_manually,
    ended_at = v_ended_at,
    end_reason_code = p_end->>'end_reason_code',
    end_reason_text = p_end->>'end_reason_text',
    end_note = p_end->>'end_note',
    winner_team_id = nullif(p_end->>'winner_team_id', '')::uuid,
    loser_team_id = nullif(p_end->>'loser_team_id', '')::uuid,
    result_type = p_end->>'result_type',
    result_text = p_end->>'result_text'
  WHERE id = v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.end_scoring_match_rpc(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.end_scoring_match_rpc(jsonb) TO authenticated;
CREATE OR REPLACE FUNCTION public.complete_scoring_match_rpc(p_end jsonb)
RETURNS void
LANGUAGE sql SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT public.end_scoring_match_rpc(p_end || '{"ended_manually":false}'::jsonb);
$$;
REVOKE ALL ON FUNCTION public.complete_scoring_match_rpc(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_scoring_match_rpc(jsonb) TO authenticated;
-- Staging installs notifications separately. An obsolete column name in this
-- trigger causes the entire scoring completion transaction to roll back.
DO $migration$
BEGIN
  IF to_regprocedure('public.trg_fn_notify_match_completed()') IS NOT NULL THEN
    EXECUTE $definition$
CREATE OR REPLACE FUNCTION public.trg_fn_notify_match_completed()
RETURNS TRIGGER AS $$
DECLARE
    v_player_rec RECORD;
    v_team_a_name TEXT;
    v_team_b_name TEXT;
    v_title TEXT;
    v_body TEXT;
BEGIN
    -- Only trigger on transition to completed status
    IF (OLD.status IS DISTINCT FROM 'completed') AND (NEW.status = 'completed') THEN
        -- Resolve team names
        SELECT name INTO v_team_a_name FROM public.teams WHERE id = NEW.team1_id;
        SELECT name INTO v_team_b_name FROM public.teams WHERE id = NEW.team2_id;

        v_title := 'Match Completed';
        v_body := COALESCE(v_team_a_name, 'Team 1') || ' vs ' || COALESCE(v_team_b_name, 'Team 2') || ' match is finished.';

        -- Find all claimed players who participated in the match
        FOR v_player_rec IN
            SELECT DISTINCT p.claimed_by_profile_id
            FROM public.match_players mp
            JOIN public.players p ON p.id = mp.player_id
            WHERE mp.match_id = NEW.id
              AND mp.is_playing_xi IS TRUE AND mp.deleted_at IS NULL
              AND p.claimed_by_profile_id IS NOT NULL
        LOOP
            PERFORM public.dispatch_notification_event(
                p_recipient_profile_id := v_player_rec.claimed_by_profile_id,
                p_type := 'match_completed',
                p_title := v_title,
                p_body := v_body,
                p_data := jsonb_build_object(
                    'match_id', NEW.id,
                    'team_a_name', v_team_a_name,
                    'team_b_name', v_team_b_name,
                    'route', '/matches/history/' || NEW.id::TEXT
                ),
                p_reference_id := NEW.id::TEXT,
                p_reference_type := 'match',
                p_idempotency_key := 'match_done_' || NEW.id::TEXT || '_' || v_player_rec.claimed_by_profile_id::TEXT
            );
        END LOOP;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;
    $definition$;
  END IF;
END;
$migration$;

NOTIFY pgrst, 'reload schema';
COMMIT;
