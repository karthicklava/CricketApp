BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;

SELECT COUNT(*) AS total_deliveries,
       COUNT(*) FILTER (WHERE deleted_at IS NULL) AS active_deliveries,
       COUNT(*) FILTER (WHERE deleted_at IS NOT NULL) AS tombstoned_deliveries,
       COUNT(*) FILTER (WHERE sequence_in_over IS NULL) AS null_sequences,
       COUNT(*) FILTER (WHERE sequence_in_over <= 0) AS nonpositive_sequences,
       COUNT(*) FILTER (
         WHERE sequence_in_over IS NULL OR sequence_in_over <= 0
       ) AS invalid_sequences
FROM public.deliveries;

SELECT match_id, innings_id, over_number, id, sequence_in_over, event_sequence, deleted_at
FROM public.deliveries
WHERE sequence_in_over IS NULL OR sequence_in_over <= 0
   OR event_sequence IS NULL OR event_sequence <= 0
ORDER BY match_id, innings_id, over_number, event_sequence, id;

-- Active duplicates are invalid. Position reuse by tombstones is listed separately.
SELECT innings_id, over_number, sequence_in_over,
       COUNT(*) AS duplicate_count,
       COUNT(*) FILTER (WHERE deleted_at IS NULL) AS active_count,
       COUNT(*) FILTER (WHERE deleted_at IS NOT NULL) AS tombstoned_count,
       array_agg(DISTINCT match_id) AS matches
FROM public.deliveries
GROUP BY innings_id, over_number, sequence_in_over
HAVING COUNT(*) > 1
ORDER BY active_count DESC, innings_id, over_number, sequence_in_over;

SELECT conname, contype, pg_get_constraintdef(oid)
FROM pg_constraint
WHERE conrelid = 'public.deliveries'::regclass
ORDER BY conname;

SELECT table_name, column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name IN ('deliveries', 'innings')
  AND column_name IN ('id', 'match_id', 'innings_id', 'over_number', 'ball_number', 'sequence_in_over', 'event_sequence')
ORDER BY table_name, column_name;

SELECT indexname, indexdef FROM pg_indexes
WHERE schemaname = 'public' AND tablename = 'deliveries'
ORDER BY indexname;

WITH active AS (
    SELECT match_id, innings_id, over_number, id, sequence_in_over, event_sequence,
           row_number() OVER (
             PARTITION BY match_id, innings_id, over_number
             ORDER BY event_sequence NULLS LAST, id
           ) AS expected_in_over,
           row_number() OVER (
             PARTITION BY match_id ORDER BY event_sequence NULLS LAST, id
           ) AS expected_in_match
    FROM public.deliveries
    WHERE deleted_at IS NULL
)
SELECT *
FROM active
WHERE sequence_in_over IS DISTINCT FROM expected_in_over
   OR event_sequence IS DISTINCT FROM expected_in_match
ORDER BY match_id, event_sequence, id;

-- Production keys are UUIDs. FKs alone do not enforce that the innings
-- and delivery belong to the same match.
SELECT d.id AS delivery_id, d.match_id, d.innings_id, i.match_id AS innings_match_id,
       d.deleted_at, i.deleted_at AS innings_deleted_at, m.deleted_at AS match_deleted_at,
       CASE
         WHEN m.id IS NULL THEN 'missing_match'
         WHEN i.id IS NULL THEN 'missing_innings'
         WHEN i.match_id IS DISTINCT FROM d.match_id THEN 'innings_match_mismatch'
         WHEN i.deleted_at IS NOT NULL THEN 'active_delivery_in_deleted_innings'
         ELSE 'active_delivery_in_deleted_match'
       END AS issue
FROM public.deliveries d
LEFT JOIN public.innings i ON i.id = d.innings_id
LEFT JOIN public.matches m ON m.id = d.match_id
WHERE m.id IS NULL OR i.id IS NULL OR i.match_id IS DISTINCT FROM d.match_id
   OR (d.deleted_at IS NULL AND (i.deleted_at IS NOT NULL OR m.deleted_at IS NOT NULL))
ORDER BY d.match_id, d.innings_id, d.event_sequence, d.id;

SELECT match_id, innings_number, array_agg(id ORDER BY id) AS active_innings_ids
FROM public.innings
WHERE deleted_at IS NULL
GROUP BY match_id, innings_number
HAVING COUNT(*) > 1
ORDER BY match_id, innings_number;

-- Reconcile the active ledger against the stored innings scoreboard.
WITH ledger AS (
    SELECT i.id, i.match_id, i.innings_number, i.total_runs, i.total_wickets,
           i.total_overs, (to_jsonb(i)->>'total_balls')::int AS stored_balls,
           COUNT(d.id) FILTER (WHERE d.is_legal) AS ledger_balls,
           COUNT(d.id) FILTER (
             WHERE d.wicket_type NOT IN ('retiredHurt', 'retiredNotOut', 'absentHurt')
           ) AS ledger_wickets,
           COALESCE(SUM(COALESCE(d.runs_batter, 0) + COALESCE(d.wide_runs, 0)
             + COALESCE(d.no_ball_runs, 0) + COALESCE(d.bye_runs, 0)
             + COALESCE(d.leg_bye_runs, 0) + COALESCE(d.penalty_runs, 0)), 0) AS ledger_runs,
           COALESCE(NULLIF(m.balls_per_over, 0), 6) AS balls_per_over
    FROM public.innings i
    JOIN public.matches m ON m.id = i.match_id
    LEFT JOIN public.deliveries d ON d.match_id = i.match_id AND d.deleted_at IS NULL
      AND d.innings_id = i.id
    WHERE i.deleted_at IS NULL AND m.deleted_at IS NULL
    GROUP BY i.id, m.balls_per_over
)
SELECT *
FROM ledger
WHERE total_runs IS DISTINCT FROM ledger_runs
   OR total_wickets IS DISTINCT FROM ledger_wickets
   OR (stored_balls IS NOT NULL AND stored_balls <> ledger_balls)
   OR round(total_overs::numeric, 4) IS DISTINCT FROM
      round((ledger_balls / balls_per_over) +
            (ledger_balls % balls_per_over)::numeric / 10, 4)
ORDER BY match_id, innings_number;

COMMIT;
