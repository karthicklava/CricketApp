BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;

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

COMMIT;
