BEGIN;

-- Internal workflow state. The trusted worker must verify recent Firebase
-- authentication before admission and fence account writes in the same
-- transaction. No app-facing request endpoint is enabled by this migration.
CREATE TABLE turfscore_deletion.jobs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  firebase_uid text UNIQUE,
  stage text NOT NULL DEFAULT 'requested'
    CHECK (stage IN ('requested', 'database_cleaned', 'completed')),
  requested_at timestamptz NOT NULL DEFAULT now(),
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
  completed_at timestamptz,
  CHECK (
    (stage = 'completed' AND completed_at IS NOT NULL AND firebase_uid IS NULL)
    OR
    (stage <> 'completed' AND completed_at IS NULL AND nullif(firebase_uid, '') IS NOT NULL
     AND firebase_uid IS NOT NULL)
  )
);

ALTER TABLE turfscore_deletion.jobs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE turfscore_deletion.jobs FROM PUBLIC, anon, authenticated;

CREATE INDEX account_deletion_jobs_retry_idx
  ON turfscore_deletion.jobs (next_attempt_at)
  WHERE stage <> 'completed';

COMMIT;
