BEGIN;

-- Internal step for the future cleanup transaction. Preserve the immutable
-- player ID and match-specific roles. Handle unmatched aliases, free text,
-- notification payloads and account records before completing the job.
CREATE FUNCTION turfscore_deletion.anonymize_retained_player(
  p_player_id uuid, p_deleting_profile_id uuid
)
RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  anonymized_any boolean;
BEGIN
  -- This function is called only from the service-role cleanup transaction.
  -- Set the existing identity trigger's internal guard at runtime under the
  -- function owner, since hosted Postgres rejects this setting in function
  -- metadata for the migration role.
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
  ), anonymized AS (
    UPDATE public.players
    SET display_name = 'Deleted Player',
        phone_normalized = NULL,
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
  SELECT EXISTS (SELECT FROM anonymized) INTO anonymized_any;
  RETURN anonymized_any;
END;
$$;

REVOKE ALL ON FUNCTION turfscore_deletion.anonymize_retained_player(uuid, uuid)
  FROM PUBLIC, anon, authenticated;

COMMIT;
