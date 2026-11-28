-- Migration: Correct active delivery-position uniqueness without fabricating history.
--
-- sequence_in_over is an event sequence, not a legal-ball number. This
-- migration is deliberately fail-closed: it never derives a sequence from
-- ball_number, event_sequence, or a constant.

BEGIN;

DO $$
DECLARE
    v_invalid_context text;
    v_duplicate_context text;
    v_constraint record;
    v_index record;
    v_old_position_key smallint[];
BEGIN
    IF to_regclass('public.deliveries') IS NULL THEN
        RAISE EXCEPTION 'public.deliveries does not exist; refusing delivery-position migration';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_attribute
        WHERE attrelid = 'public.deliveries'::regclass
          AND attname = 'sequence_in_over'
          AND NOT attisdropped
    ) THEN
        RAISE EXCEPTION
            'public.deliveries.sequence_in_over does not exist; create and deterministically repair it in a separate approved migration';
    END IF;

    LOCK TABLE public.deliveries IN ACCESS EXCLUSIVE MODE;

    SELECT string_agg(format('match_id=%s innings_id=%s', match_id, innings_id), ', ')
      INTO v_invalid_context
      FROM (
        SELECT DISTINCT match_id, innings_id
        FROM public.deliveries
        WHERE sequence_in_over IS NULL OR sequence_in_over <= 0
        ORDER BY match_id, innings_id
        LIMIT 25
      ) affected;

    IF v_invalid_context IS NOT NULL THEN
        RAISE EXCEPTION
            'Invalid delivery sequence_in_over values found (%). No data was changed. Determine authoritative event ordering and apply a separate deterministic repair migration.',
            v_invalid_context;
    END IF;

    SELECT string_agg(format('innings_id=%s over_number=%s sequence_in_over=%s count=%s', innings_id, over_number, sequence_in_over, duplicate_count), ', ')
      INTO v_duplicate_context
      FROM (
        SELECT innings_id, over_number, sequence_in_over, count(*) AS duplicate_count
        FROM public.deliveries
        WHERE deleted_at IS NULL
        GROUP BY innings_id, over_number, sequence_in_over
        HAVING count(*) > 1
        ORDER BY innings_id, over_number, sequence_in_over
        LIMIT 25
      ) duplicates;

    IF v_duplicate_context IS NOT NULL THEN
        RAISE EXCEPTION
            'Duplicate active delivery positions found (%). No data was changed. Reconcile authoritative event ordering in a separate deterministic repair migration.',
            v_duplicate_context;
    END IF;

    -- A default of 1 silently creates a false event position.
    ALTER TABLE public.deliveries
        ALTER COLUMN sequence_in_over DROP DEFAULT,
        ALTER COLUMN sequence_in_over SET NOT NULL;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public.deliveries'::regclass
          AND conname = 'deliveries_sequence_in_over_positive'
    ) THEN
        ALTER TABLE public.deliveries
            ADD CONSTRAINT deliveries_sequence_in_over_positive
            CHECK (sequence_in_over > 0);
    END IF;

    SELECT ARRAY[
        (SELECT attnum FROM pg_attribute WHERE attrelid = 'public.deliveries'::regclass AND attname = 'innings_id' AND NOT attisdropped),
        (SELECT attnum FROM pg_attribute WHERE attrelid = 'public.deliveries'::regclass AND attname = 'over_number' AND NOT attisdropped),
        (SELECT attnum FROM pg_attribute WHERE attrelid = 'public.deliveries'::regclass AND attname = 'ball_number' AND NOT attisdropped)
    ]::smallint[] INTO v_old_position_key;

    -- Only remove unique constraints on public.deliveries with exactly the
    -- known incorrect key. Primary keys, FKs, RLS, ownership and cascades stay.
    FOR v_constraint IN
        SELECT conname
        FROM pg_constraint
        WHERE conrelid = 'public.deliveries'::regclass
          AND contype = 'u'
          AND conkey::smallint[] = v_old_position_key
    LOOP
        EXECUTE format('ALTER TABLE public.deliveries DROP CONSTRAINT %I', v_constraint.conname);
    END LOOP;

    -- Some deployments created the faulty key as a standalone unique index
    -- rather than a named table constraint. Remove only that exact index.
    FOR v_index IN
        SELECT index_class.relname AS index_name
        FROM pg_index index_def
        JOIN pg_class index_class ON index_class.oid = index_def.indexrelid
        LEFT JOIN pg_constraint constraint_def
          ON constraint_def.conindid = index_def.indexrelid
        WHERE index_def.indrelid = 'public.deliveries'::regclass
          AND index_def.indisunique
          AND NOT index_def.indisprimary
          AND index_def.indpred IS NULL
          AND ARRAY(SELECT unnest(index_def.indkey)) = v_old_position_key
          AND constraint_def.oid IS NULL
    LOOP
        EXECUTE format('DROP INDEX public.%I', v_index.index_name);
    END LOOP;

    -- Undo is a deleted_at tombstone. A partial unique index protects active
    -- positions while allowing a replacement delivery after a synced undo.
    -- PostgreSQL cannot express a partial unique index as a table constraint.
    IF to_regclass('public.uq_deliveries_active_position') IS NULL THEN
        CREATE UNIQUE INDEX uq_deliveries_active_position
            ON public.deliveries (innings_id, over_number, sequence_in_over)
            WHERE deleted_at IS NULL;
    ELSIF NOT EXISTS (
        SELECT 1 FROM pg_index
        WHERE indexrelid = 'public.uq_deliveries_active_position'::regclass
          AND indrelid = 'public.deliveries'::regclass
          AND indisunique AND indisvalid AND indnkeyatts = 3
          AND pg_get_indexdef(indexrelid, 1, false) = 'innings_id'
          AND pg_get_indexdef(indexrelid, 2, false) = 'over_number'
          AND pg_get_indexdef(indexrelid, 3, false) = 'sequence_in_over'
          AND pg_get_expr(indpred, indrelid) = '(deleted_at IS NULL)'
    ) THEN
        RAISE EXCEPTION 'Existing active delivery index has an unexpected definition';
    END IF;
END $$;

-- Older baselines did not expose the legal-ball count. Preserve deployed
-- definitions and historical values; new writers populate this column.
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS total_balls INTEGER;

-- A deletion can reach the server before an in-flight insert. Keep a narrow,
-- RLS-protected tombstone registry so the later insert is rejected rather than
-- recreating an undone delivery. This is not a service-role bypass: both RPCs
-- run as the caller and delivery/match RLS remains in force.
CREATE TABLE IF NOT EXISTS public.delivery_tombstones (
    delivery_id UUID NOT NULL,
    match_id UUID NOT NULL REFERENCES public.matches(id) ON DELETE CASCADE,
    deleted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (match_id, delivery_id)
);

ALTER TABLE public.delivery_tombstones ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Delivery tombstones access" ON public.delivery_tombstones;
CREATE POLICY "Delivery tombstones access" ON public.delivery_tombstones FOR SELECT
  USING (EXISTS (
      SELECT 1 FROM public.matches m
      WHERE m.id = match_id
        AND m.created_by_profile_id = public.current_profile_id()
        AND m.deleted_at IS NULL
  ));

DROP POLICY IF EXISTS "Delivery tombstones insert" ON public.delivery_tombstones;
CREATE POLICY "Delivery tombstones insert" ON public.delivery_tombstones FOR INSERT
  WITH CHECK (EXISTS (
      SELECT 1 FROM public.matches m
      WHERE m.id = match_id
        AND m.created_by_profile_id = public.current_profile_id()
        AND m.deleted_at IS NULL
  ));

REVOKE ALL ON TABLE public.delivery_tombstones FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON TABLE public.delivery_tombstones TO authenticated;

-- Cover legacy clients that write to the table instead of using the RPC.
CREATE OR REPLACE FUNCTION public.reject_tombstoned_delivery_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.deleted_at IS NULL THEN
        PERFORM pg_advisory_xact_lock(hashtextextended(NEW.id::text, 0));

        IF (TG_OP = 'UPDATE' AND OLD.deleted_at IS NOT NULL) OR EXISTS (
            SELECT 1 FROM public.delivery_tombstones
            WHERE delivery_id = NEW.id AND match_id = NEW.match_id
        ) THEN
            RAISE EXCEPTION USING ERRCODE = '22000', MESSAGE = 'Delivery is tombstoned';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS reject_tombstoned_delivery_write ON public.deliveries;
CREATE TRIGGER reject_tombstoned_delivery_write
BEFORE INSERT OR UPDATE OF id, match_id, deleted_at ON public.deliveries
FOR EACH ROW EXECUTE FUNCTION public.reject_tombstoned_delivery_write();

-- Serialize scoreboard recomputation per innings. Rebuild from active rows
-- so a retried create or delete cannot increment the totals twice.
CREATE OR REPLACE FUNCTION public.refresh_delivery_innings_totals()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_innings_id UUID;
    v_legacy_key TEXT;
    v_balls_per_over INT;
    v_stored_runs INT;
    v_stored_wickets INT;
    v_stored_overs NUMERIC;
    v_stored_balls INT;
    v_previous_runs INT;
    v_previous_wickets INT;
    v_previous_balls INT;
    v_runs INT;
    v_wickets INT;
    v_legal_balls INT;
BEGIN
    SELECT i.id, i.match_id::text || '_inn_' || i.innings_number,
           COALESCE(NULLIF(m.balls_per_over, 0), 6),
           i.total_runs, i.total_wickets, i.total_overs,
           (to_jsonb(i)->>'total_balls')::INT
      INTO v_innings_id, v_legacy_key, v_balls_per_over,
           v_stored_runs, v_stored_wickets, v_stored_overs, v_stored_balls
    FROM public.innings i
    JOIN public.matches m ON m.id = i.match_id
    WHERE i.match_id = NEW.match_id AND i.deleted_at IS NULL
      AND (i.id::text = NEW.innings_id::text OR
           i.match_id::text || '_inn_' || i.innings_number = NEW.innings_id::text)
    FOR NO KEY UPDATE OF i;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    WITH before_and_after AS (
        SELECT d.id, COALESCE(d.runs_batter, 0) + COALESCE(d.wide_runs, 0)
                   + COALESCE(d.no_ball_runs, 0) + COALESCE(d.bye_runs, 0)
                   + COALESCE(d.leg_bye_runs, 0) + COALESCE(d.penalty_runs, 0) AS runs,
               d.wicket_type NOT IN ('retiredHurt', 'retiredNotOut', 'absentHurt') AS wicket,
               d.is_legal, d.id <> NEW.id AS was_active, true AS is_active
        FROM public.deliveries d
        WHERE d.match_id = NEW.match_id AND d.deleted_at IS NULL
          AND d.innings_id::text IN (v_innings_id::text, v_legacy_key)
        UNION ALL
        SELECT OLD.id, COALESCE(OLD.runs_batter, 0) + COALESCE(OLD.wide_runs, 0)
                       + COALESCE(OLD.no_ball_runs, 0) + COALESCE(OLD.bye_runs, 0)
                       + COALESCE(OLD.leg_bye_runs, 0) + COALESCE(OLD.penalty_runs, 0),
               OLD.wicket_type NOT IN ('retiredHurt', 'retiredNotOut', 'absentHurt'),
               OLD.is_legal, true, false
        WHERE TG_OP = 'UPDATE' AND OLD.deleted_at IS NULL
    )
    SELECT COALESCE(SUM(runs) FILTER (WHERE was_active), 0),
           COUNT(*) FILTER (WHERE was_active AND wicket),
           COUNT(*) FILTER (WHERE was_active AND is_legal),
           COALESCE(SUM(runs) FILTER (WHERE is_active), 0),
           COUNT(*) FILTER (WHERE is_active AND wicket),
           COUNT(*) FILTER (WHERE is_active AND is_legal)
      INTO v_previous_runs, v_previous_wickets, v_previous_balls,
           v_runs, v_wickets, v_legal_balls
    FROM before_and_after;

    -- A previously incomplete ledger must never overwrite the scoreboard.
    -- Recovered events can close the discrepancy without rewriting history.
    IF v_stored_runs IS DISTINCT FROM v_previous_runs OR
       v_stored_wickets IS DISTINCT FROM v_previous_wickets OR
       (v_stored_balls IS NOT NULL AND v_stored_balls <> v_previous_balls) OR
       round(v_stored_overs, 4) IS DISTINCT FROM
           round(v_previous_balls / v_balls_per_over
                 + (v_previous_balls % v_balls_per_over) / 10.0, 4)
    THEN
        RETURN NULL;
    END IF;

    UPDATE public.innings
    SET total_runs = v_runs,
        total_wickets = v_wickets,
        total_overs = v_legal_balls / v_balls_per_over
                      + (v_legal_balls % v_balls_per_over) / 10.0
    WHERE id = v_innings_id;

    -- Some deployed innings schemas also store a materialized legal-ball count.
    IF EXISTS (
        SELECT 1 FROM pg_attribute
        WHERE attrelid = 'public.innings'::regclass AND attname = 'total_balls'
          AND NOT attisdropped AND attgenerated = ''
    ) THEN
        EXECUTE 'UPDATE public.innings SET total_balls = $1 WHERE id = $2'
        USING v_legal_balls, v_innings_id;
    END IF;

    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS refresh_delivery_innings_totals ON public.deliveries;
CREATE TRIGGER refresh_delivery_innings_totals
AFTER INSERT OR UPDATE OF deleted_at, runs_batter, wide_runs, no_ball_runs,
    bye_runs, leg_bye_runs, penalty_runs, wicket_type, is_legal
ON public.deliveries
FOR EACH ROW EXECUTE FUNCTION public.refresh_delivery_innings_totals();

CREATE OR REPLACE FUNCTION public.tombstone_delivery_rpc(
    p_delivery_id UUID,
    p_match_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended(p_match_id::text, 1));
    PERFORM pg_advisory_xact_lock(hashtextextended(p_delivery_id::text, 0));

    INSERT INTO public.delivery_tombstones (delivery_id, match_id)
    VALUES (p_delivery_id, p_match_id)
    ON CONFLICT (match_id, delivery_id) DO NOTHING;

    UPDATE public.deliveries
    SET deleted_at = COALESCE(deleted_at, now())
    WHERE id = p_delivery_id
      AND match_id = p_match_id;

    RETURN jsonb_build_object('status', 'tombstoned', 'delivery_id', p_delivery_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.upsert_delivery_event_rpc(p_delivery JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_id UUID := (p_delivery->>'id')::UUID;
    v_match_id UUID := (p_delivery->>'match_id')::UUID;
    v_innings_id public.deliveries.innings_id%TYPE;
    v_saved_id UUID;
    v_innings_number INT := (p_delivery->>'innings_number')::INT;
    v_event_sequence INT := (p_delivery->>'event_sequence')::INT;
BEGIN
    IF v_id IS NULL OR v_match_id IS NULL OR
       COALESCE(v_event_sequence, 0) <= 0 OR
       COALESCE((p_delivery->>'sequence_in_over')::INT, 0) <= 0 THEN
        RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'Invalid immutable delivery payload';
    END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended(v_match_id::text, 1));
    PERFORM pg_advisory_xact_lock(hashtextextended(v_id::text, 0));

    IF EXISTS (
        SELECT 1 FROM public.delivery_tombstones
        WHERE delivery_id = v_id AND match_id = v_match_id
    ) OR EXISTS (
        SELECT 1 FROM public.deliveries
        WHERE id = v_id AND match_id = v_match_id AND deleted_at IS NOT NULL
    ) THEN
        RETURN jsonb_build_object('status', 'tombstoned', 'delivery_id', v_id);
    END IF;

    -- Decode innings_id with the deployed column type (text or uuid).
    v_innings_id := (jsonb_populate_record(NULL::public.deliveries,
        jsonb_build_object('innings_id', p_delivery->'innings_id'))).innings_id;

    IF EXISTS (
        SELECT 1 FROM public.deliveries
        WHERE match_id = v_match_id AND deleted_at IS NULL
          AND event_sequence = v_event_sequence AND id <> v_id
          AND (innings_id, over_number, sequence_in_over) IS DISTINCT FROM
              (v_innings_id, (p_delivery->>'over_number')::INT,
               (p_delivery->>'sequence_in_over')::INT)
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22000', MESSAGE = 'Match event order conflict';
    END IF;

    IF v_innings_number IN (1, 2) THEN
        INSERT INTO public.innings (
            id, match_id, innings_number, batting_team_id, bowling_team_id
        ) VALUES (
            v_innings_id::text::UUID, v_match_id, v_innings_number,
            (p_delivery->>'batting_team_id')::UUID,
            (p_delivery->>'bowling_team_id')::UUID
        )
        ON CONFLICT (id) DO NOTHING;

    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.innings
        WHERE id::text = v_innings_id::text
          AND match_id = v_match_id
          AND (v_innings_number IS NULL OR innings_number = v_innings_number)
          AND deleted_at IS NULL
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22000', MESSAGE = 'Delivery innings mismatch';
    END IF;

    INSERT INTO public.deliveries (
        id, match_id, innings_id, over_number, ball_number, event_sequence,
        sequence_in_over, striker_id, non_striker_id, bowler_id, runs_batter,
        extras_type, extras_runs, wide_runs, no_ball_runs, bye_runs,
        leg_bye_runs, penalty_runs, is_legal, is_boundary_four,
        is_boundary_six, wicket_type, dismissed_player_id, fielder_id,
        scorer_device_id
    ) VALUES (
        v_id, v_match_id, v_innings_id,
        (p_delivery->>'over_number')::INT, (p_delivery->>'ball_number')::INT,
        v_event_sequence,
        (p_delivery->>'sequence_in_over')::INT,
        (p_delivery->>'striker_id')::UUID, (p_delivery->>'non_striker_id')::UUID,
        (p_delivery->>'bowler_id')::UUID,
        COALESCE((p_delivery->>'runs_batter')::INT, 0),
        COALESCE(p_delivery->>'extras_type', 'none'),
        COALESCE((p_delivery->>'extras_runs')::INT, 0),
        COALESCE((p_delivery->>'wide_runs')::INT, 0),
        COALESCE((p_delivery->>'no_ball_runs')::INT, 0),
        COALESCE((p_delivery->>'bye_runs')::INT, 0),
        COALESCE((p_delivery->>'leg_bye_runs')::INT, 0),
        COALESCE((p_delivery->>'penalty_runs')::INT, 0),
        COALESCE((p_delivery->>'is_legal')::BOOLEAN, true),
        COALESCE((p_delivery->>'is_boundary_four')::BOOLEAN, false),
        COALESCE((p_delivery->>'is_boundary_six')::BOOLEAN, false),
        p_delivery->>'wicket_type', (p_delivery->>'dismissed_player_id')::UUID,
        (p_delivery->>'fielder_id')::UUID, p_delivery->>'scorer_device_id'
    )
    ON CONFLICT (id) DO UPDATE
      SET id = public.deliveries.id
      WHERE public.deliveries.deleted_at IS NULL
        AND ROW(
            public.deliveries.match_id,
            public.deliveries.innings_id,
            public.deliveries.over_number,
            public.deliveries.ball_number,
            public.deliveries.event_sequence,
            public.deliveries.sequence_in_over,
            public.deliveries.striker_id,
            public.deliveries.non_striker_id,
            public.deliveries.bowler_id,
            public.deliveries.runs_batter,
            public.deliveries.extras_type,
            public.deliveries.extras_runs,
            public.deliveries.wide_runs,
            public.deliveries.no_ball_runs,
            public.deliveries.bye_runs,
            public.deliveries.leg_bye_runs,
            public.deliveries.penalty_runs,
            public.deliveries.is_legal,
            public.deliveries.is_boundary_four,
            public.deliveries.is_boundary_six,
            public.deliveries.wicket_type,
            public.deliveries.dismissed_player_id,
            public.deliveries.fielder_id,
            public.deliveries.scorer_device_id
        ) IS NOT DISTINCT FROM ROW(
            excluded.match_id,
            excluded.innings_id,
            excluded.over_number,
            excluded.ball_number,
            excluded.event_sequence,
            excluded.sequence_in_over,
            excluded.striker_id,
            excluded.non_striker_id,
            excluded.bowler_id,
            excluded.runs_batter,
            excluded.extras_type,
            excluded.extras_runs,
            excluded.wide_runs,
            excluded.no_ball_runs,
            excluded.bye_runs,
            excluded.leg_bye_runs,
            excluded.penalty_runs,
            excluded.is_legal,
            excluded.is_boundary_four,
            excluded.is_boundary_six,
            excluded.wicket_type,
            excluded.dismissed_player_id,
            excluded.fielder_id,
            excluded.scorer_device_id
        )
    RETURNING id INTO v_saved_id;

    IF v_saved_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = '22000', MESSAGE = 'Delivery event ID payload mismatch';
    END IF;

    RETURN jsonb_build_object('status', 'active', 'delivery_id', v_id);
END;
$$;

REVOKE ALL ON FUNCTION public.tombstone_delivery_rpc(UUID, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.upsert_delivery_event_rpc(JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.tombstone_delivery_rpc(UUID, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.upsert_delivery_event_rpc(JSONB) TO authenticated;


COMMIT;
