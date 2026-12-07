BEGIN;

-- Keep the name recorded in a qualifying shared scorecard, while removing
-- account identifiers and preferences. Match names are disclosed as retained
-- historical information in the privacy and deletion pages.
CREATE OR REPLACE FUNCTION turfscore_deletion.anonymize_retained_player(
  p_player_id uuid, p_deleting_profile_id uuid
)
RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  detached_any boolean;
BEGIN
  PERFORM pg_catalog.set_config('turfscore.internal_claim_active', 'true', true);

  WITH target AS MATERIALIZED (
    SELECT id, phone_normalized
    FROM public.players
    WHERE id = p_player_id AND claimed_by_profile_id = p_deleting_profile_id
    FOR UPDATE
  ), removed_rosters AS (
    DELETE FROM public.team_players tp USING target t
    WHERE tp.player_id = t.id
    RETURNING tp.player_id
  ), unlinked AS (
    DELETE FROM public.historical_player_links l USING target t
    WHERE l.canonical_player_id = t.id OR l.historical_player_id = t.id
    RETURNING l.historical_player_id, l.canonical_player_id, l.verified_phone
  ), detached AS (
    UPDATE public.players
    SET phone_normalized = NULL,
        claimed_by_profile_id = NULL,
        created_by_profile_id = CASE
          WHEN created_by_profile_id = p_deleting_profile_id THEN NULL
          ELSE created_by_profile_id
        END,
        role = 'allRounder',
        batting_style = 'notSet',
        bowling_style = 'notSet',
        jersey_number = NULL,
        updated_at = pg_catalog.statement_timestamp()
    WHERE id IN (SELECT id FROM target)
       OR (claimed_by_profile_id IS NULL AND EXISTS (
         SELECT FROM unlinked l JOIN target t ON t.id = l.canonical_player_id
         WHERE l.historical_player_id = players.id
           AND l.verified_phone = t.phone_normalized
           AND l.verified_phone = players.phone_normalized
       ))
    RETURNING 1
  )
  SELECT EXISTS (SELECT FROM detached) INTO detached_any;
  RETURN detached_any;
END;
$$;

REVOKE ALL ON FUNCTION turfscore_deletion.anonymize_retained_player(uuid, uuid)
  FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION turfscore_deletion.anonymize_retained_player(uuid, uuid) IS
  'Detaches account identity and private preferences but preserves the recorded display name and immutable player ID for eligible shared scorecards.';

COMMIT;
