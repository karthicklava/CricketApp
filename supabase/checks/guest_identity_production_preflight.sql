BEGIN READ ONLY;
SET LOCAL statement_timeout = '10s';

-- Canonical identity cardinality. Return aggregate counts only.
SELECT
  (SELECT count(*) FROM (
    SELECT firebase_uid FROM public.profiles
    WHERE deleted_at IS NULL AND firebase_uid IS NOT NULL
    GROUP BY firebase_uid HAVING count(*) > 1
  ) AS duplicates) AS duplicate_firebase_identities,
  (SELECT count(*) FROM (
    SELECT claimed_by_profile_id FROM public.players
    WHERE deleted_at IS NULL AND claimed_by_profile_id IS NOT NULL
    GROUP BY claimed_by_profile_id HAVING count(*) > 1
  ) AS duplicates) AS duplicate_canonical_players,
  (SELECT count(*) FROM public.profiles pr
    WHERE pr.deleted_at IS NULL AND pr.firebase_uid IS NOT NULL
      AND NOT EXISTS (SELECT FROM public.players p
        WHERE p.deleted_at IS NULL AND p.claimed_by_profile_id = pr.id)
  ) AS profiles_without_canonical_player;

-- Historical candidates and ambiguity without returning names or phones.
WITH completed_candidates AS (
  SELECT DISTINCT p.id, p.phone_normalized, lower(trim(p.display_name)) AS name
  FROM public.players p
  JOIN public.match_players mp ON mp.player_id = p.id
  JOIN public.matches m ON m.id = mp.match_id
  WHERE p.deleted_at IS NULL AND p.claimed_by_profile_id IS NULL
    AND p.phone_normalized ~ '^[+][1-9][0-9]{7,14}$'
    AND mp.deleted_at IS NULL AND mp.is_playing_xi
    AND m.deleted_at IS NULL AND m.status = 'completed'
    AND mp.team_id IN (m.team1_id, m.team2_id)
),
candidate_groups AS (
  SELECT phone_normalized, count(*) AS players, count(DISTINCT name) AS names
  FROM completed_candidates GROUP BY phone_normalized
)
SELECT count(*) AS candidate_phone_groups,
  count(*) FILTER (WHERE players > 1) AS groups_with_multiple_player_ids,
  count(*) FILTER (WHERE names > 1) AS groups_with_multiple_names
FROM candidate_groups;

-- Actual foreign keys and access policies on scoring data.
SELECT conrelid::regclass AS referencing_table, conname,
  pg_get_constraintdef(oid) AS definition
FROM pg_constraint
WHERE contype = 'f' AND confrelid = 'public.players'::regclass
ORDER BY conrelid::regclass::text, conname;

SELECT tablename, policyname, cmd, roles, qual, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('profiles', 'players', 'teams', 'team_players', 'matches',
                    'match_players', 'innings', 'deliveries')
ORDER BY tablename, policyname;

SELECT c.relname AS table_name, i.relname AS index_name,
  ix.indisvalid AS valid, pg_get_indexdef(i.oid) AS definition
FROM pg_index ix
JOIN pg_class c ON c.oid = ix.indrelid
JOIN pg_class i ON i.oid = ix.indexrelid
WHERE c.relnamespace = 'public'::regnamespace AND ix.indisunique
  AND c.relname IN ('profiles', 'players', 'team_players', 'matches',
                    'match_players', 'innings', 'deliveries')
ORDER BY c.relname, i.relname;

SELECT p.oid::regprocedure AS rpc, p.prosecdef AS security_definer,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_can_execute,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_can_execute
FROM pg_proc p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('bootstrap_user_profile_rpc', 'sync_user_identity_rpc',
    'claim_player_identity_rpc', 'get_guest_player_profile_setup_rpc',
    'complete_player_profile_setup_rpc', 'reconcile_my_historical_players_rpc',
    'can_read_participant_scorecard',
    'get_participant_scorecard_directory_rpc', 'complete_scoring_match_rpc',
    'end_scoring_match_rpc', 'tombstone_delivery_rpc', 'upsert_delivery_event_rpc')
ORDER BY p.oid::regprocedure::text;

ROLLBACK;
