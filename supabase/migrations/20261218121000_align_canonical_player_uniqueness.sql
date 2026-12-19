BEGIN;

-- Production retained an older, global phone index. The approved canonical
-- identity model permits separate guest aliases with the same phone; only
-- verified identity reconciliation can associate those aliases to an account.
-- Preserve one active canonical player per registered profile before removing
-- the obsolete global phone restriction. No player rows or IDs are rewritten.
CREATE UNIQUE INDEX IF NOT EXISTS idx_players_one_canonical_per_profile
  ON public.players (claimed_by_profile_id)
  WHERE claimed_by_profile_id IS NOT NULL AND deleted_at IS NULL;

DO $$
DECLARE
  legacy_oid oid := to_regclass('public.uq_players_phone_normalized');
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_catalog.pg_index i
    WHERE i.indexrelid = 'public.idx_players_one_canonical_per_profile'::regclass
      AND i.indrelid = 'public.players'::regclass
      AND i.indisunique AND i.indisvalid AND i.indisready
      AND i.indnkeyatts = 1
      AND pg_catalog.pg_get_indexdef(i.indexrelid, 1, true) = 'claimed_by_profile_id'
      AND pg_catalog.pg_get_expr(i.indpred, i.indrelid) =
        '((claimed_by_profile_id IS NOT NULL) AND (deleted_at IS NULL))'
  ) THEN
    RAISE EXCEPTION 'Canonical player uniqueness must be valid before migration';
  END IF;
  IF legacy_oid IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT FROM pg_catalog.pg_index i
      WHERE i.indexrelid = legacy_oid
        AND i.indrelid = 'public.players'::regclass
        AND i.indisunique
        AND i.indnkeyatts = 1
        AND pg_catalog.pg_get_indexdef(i.indexrelid, 1, true) = 'phone_normalized'
        AND pg_catalog.pg_get_expr(i.indpred, i.indrelid) = '(phone_normalized IS NOT NULL)'
    ) THEN
      RAISE EXCEPTION 'Unexpected legacy phone index definition; review before migration';
    END IF;
    DROP INDEX public.uq_players_phone_normalized;
  END IF;
END;
$$;

COMMIT;
