-- OWNER REVIEW ONLY. Defaults to a rollback-only rehearsal.
-- Run in a cloud-write maintenance window. Execute the missing-event phase
-- only after independent review and verified replay of the original event.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL turfscore.repair_phase = 'complete';
-- For the second phase, select 'after_event_7' above and supply the UUID
-- independently verified against the original device's event 7.
SET LOCAL turfscore.original_event_7_id = '';
LOCK TABLE public.matches, public.innings, public.deliveries IN SHARE ROW EXCLUSIVE MODE;

CREATE TEMP TABLE historical_ball_review ON COMMIT DROP AS
WITH expected(match_id, innings_number, legal_balls, requires_event_7) AS (
    VALUES
      ('13f79c31-4107-45e7-8b73-178d887ae141'::uuid, 1,  9, false),
      ('13f79c31-4107-45e7-8b73-178d887ae141'::uuid, 2, 12, false),
      ('77f05ed4-9320-43e3-90cf-b52e48f0f4ae'::uuid, 1, 12, false),
      ('77f05ed4-9320-43e3-90cf-b52e48f0f4ae'::uuid, 2, 11, false),
      ('9e2c6b07-c55b-4eb2-a8b5-df460110bb23'::uuid, 1, 12, true),
      ('9e2c6b07-c55b-4eb2-a8b5-df460110bb23'::uuid, 2,  5, false),
      ('f39b2882-e454-4f8b-81d2-32c7cb576728'::uuid, 1, 12, false),
      ('f39b2882-e454-4f8b-81d2-32c7cb576728'::uuid, 2, 12, false)
), active AS (
    SELECT d.*,
           row_number() OVER (PARTITION BY d.innings_id, d.over_number
                              ORDER BY d.event_sequence, d.id) AS expected_in_over,
           row_number() OVER (PARTITION BY d.match_id
                              ORDER BY d.event_sequence, d.id) AS expected_in_match
    FROM public.deliveries d
    WHERE d.deleted_at IS NULL
      AND (d.match_id IN (SELECT match_id FROM expected)
           OR d.innings_id IN (SELECT i.id FROM public.innings i
                               JOIN expected e USING (match_id, innings_number)))
), measured AS (
    SELECT e.*, i.id AS innings_id,
           (to_jsonb(i)->>'total_balls')::int AS stored_balls,
           i.total_runs AS stored_runs, i.total_wickets AS stored_wickets,
           round(i.total_overs::numeric, 4) AS stored_overs,
           ledger.balls AS ledger_balls, ledger.runs AS ledger_runs,
           ledger.wickets AS ledger_wickets,
           round(ledger.balls / rules.balls_per_over +
                 (ledger.balls % rules.balls_per_over) / 10.0, 4) AS ledger_overs,
           ledger.positions_valid,
           CASE WHEN e.requires_event_7 THEN
               i.id = 'ce7a97d3-684f-5467-a52f-6f771cb21038'::uuid
               AND EXISTS (SELECT 1 FROM active d WHERE d.match_id = e.match_id
                           AND d.innings_id = i.id AND d.event_sequence = 7)
               AND NOT EXISTS (SELECT 1 FROM active d WHERE d.match_id = e.match_id
                               AND d.event_sequence IS DISTINCT FROM d.expected_in_match)
               ELSE true
           END AS recovery_verified
    FROM expected e
    LEFT JOIN public.matches m ON m.id = e.match_id AND m.deleted_at IS NULL
    LEFT JOIN public.innings i ON i.match_id = m.id AND i.innings_number = e.innings_number
                              AND i.deleted_at IS NULL
    CROSS JOIN LATERAL (SELECT COALESCE(NULLIF(m.balls_per_over, 0), 6) AS balls_per_over) rules
    CROSS JOIN LATERAL (
        SELECT count(*) FILTER (WHERE d.is_legal) AS balls,
               coalesce(sum(coalesce(d.runs_batter, 0) + coalesce(d.wide_runs, 0)
                 + coalesce(d.no_ball_runs, 0) + coalesce(d.bye_runs, 0)
                 + coalesce(d.leg_bye_runs, 0) + coalesce(d.penalty_runs, 0)), 0) AS runs,
               count(*) FILTER (
                 WHERE d.wicket_type NOT IN ('retiredHurt', 'retiredNotOut', 'absentHurt')
               ) AS wickets,
               coalesce(bool_and(d.match_id = e.match_id AND d.event_sequence > 0
                 AND d.event_sequence IS NOT NULL AND d.is_legal IS NOT NULL
                 AND d.sequence_in_over IS NOT DISTINCT FROM d.expected_in_over), false)
                 AND count(DISTINCT d.event_sequence) = count(*) AS positions_valid
        FROM active d WHERE d.innings_id = i.id
    ) ledger
)
SELECT *,
       coalesce(innings_id IS NOT NULL AND recovery_verified AND positions_valid
          AND stored_balls IN (0, legal_balls)
          AND ledger_balls = legal_balls
          AND stored_runs = ledger_runs AND stored_wickets = ledger_wickets
          AND stored_overs = ledger_overs, false) AS eligible
FROM measured
ORDER BY match_id, innings_number;

DO $$
DECLARE
    phase text := current_setting('turfscore.repair_phase');
    original_event_id uuid := NULLIF(current_setting('turfscore.original_event_7_id'), '')::uuid;
    expected_count int;
    actual_count int;
    eligible_count int;
BEGIN
    IF phase NOT IN ('complete', 'after_event_7') THEN
        RAISE EXCEPTION 'Unknown historical repair phase';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_attribute
        WHERE attrelid = 'public.innings'::regclass AND attname = 'total_balls'
          AND NOT attisdropped AND attgenerated = ''
    ) THEN
        RAISE EXCEPTION 'Expected a writable innings.total_balls column';
    END IF;
    IF phase = 'after_event_7' AND NOT EXISTS (
        SELECT 1 FROM public.deliveries
        WHERE id = original_event_id
          AND match_id = '9e2c6b07-c55b-4eb2-a8b5-df460110bb23'::uuid
          AND innings_id = 'ce7a97d3-684f-5467-a52f-6f771cb21038'::uuid
          AND event_sequence = 7 AND deleted_at IS NULL
    ) THEN
        RAISE EXCEPTION 'Historical repair blocked: approved original event 7 is absent';
    END IF;
    expected_count := CASE WHEN phase = 'complete' THEN 7 ELSE 1 END;

    SELECT count(*), count(*) FILTER (WHERE eligible)
      INTO actual_count, eligible_count
    FROM historical_ball_review
    WHERE requires_event_7 = (phase = 'after_event_7');

    IF actual_count <> expected_count OR eligible_count <> expected_count THEN
        RAISE EXCEPTION 'Historical repair blocked: expected %, found %, eligible %',
            expected_count, actual_count, eligible_count;
    END IF;
END $$;

UPDATE public.innings i
SET total_balls = r.legal_balls
FROM historical_ball_review r
WHERE r.innings_id = i.id AND r.eligible
  AND r.requires_event_7 = (current_setting('turfscore.repair_phase') = 'after_event_7')
  AND i.total_balls = 0
RETURNING i.match_id, i.id AS innings_id, i.innings_number, i.total_balls;

-- Replace with COMMIT only in a separately approved execution copy.
ROLLBACK;
