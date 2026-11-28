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
  v_ended_at timestamptz := (p_end->>'ended_at')::timestamptz;
  v_match public.matches%ROWTYPE;
  v_events jsonb;
BEGIN
  IF v_id IS NULL OR v_ended_at IS NULL OR v_status IS NULL
     OR v_status NOT IN ('completed','abandoned','noResult','cancelled')
     OR jsonb_typeof(p_end->'delivery_ids') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'Invalid manual match end';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_id::text, 1));
  SELECT * INTO v_match FROM public.matches
  WHERE id = v_id AND created_by_profile_id = public.current_profile_id()
    AND deleted_at IS NULL
  FOR NO KEY UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Match is unavailable';
  END IF;

  IF v_match.ended_manually AND v_match.ended_at = v_ended_at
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

  UPDATE public.matches SET
    status = v_status,
    ended_manually = true,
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
COMMIT;
