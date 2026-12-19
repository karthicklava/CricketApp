-- Metadata only. Includes indirect dependencies through scoring and identity tables.
SELECT c.conrelid::regclass AS child, c.confrelid::regclass AS parent,
       c.conname, pg_get_constraintdef(c.oid) AS relationship
FROM pg_constraint c JOIN pg_namespace n ON n.oid=c.connamespace
WHERE c.contype='f' AND n.nspname='public'
ORDER BY 2, 1, 3;

-- Check identity and archive tables without reading customer rows.
WITH expected(relation_name) AS (
  VALUES ('public.profiles'), ('public.players'), ('public.historical_player_links'),
         ('public.matches'), ('public.match_players'), ('public.innings'),
         ('public.deliveries'), ('public.delivery_tombstones'), ('public.notifications'),
         ('public.user_devices'), ('public.notification_preferences'),
         ('turfscore_deletion.jobs'), ('turfscore_deletion.archived_matches'),
         ('turfscore_deletion.revoked_identities')
)
SELECT relation_name, to_regclass(relation_name) IS NOT NULL AS present
FROM expected
ORDER BY relation_name;

-- Confirm only the trusted service role can operate the job queue.
WITH expected(signature) AS (
  VALUES ('public.request_account_deletion_job(text)'),
         ('public.lease_account_deletion_job()'),
         ('public.clean_account_deletion_job(uuid)'),
         ('public.finish_account_deletion_job(uuid)'),
         ('public.purge_expired_account_deletion_markers()')
)
SELECT signature, to_regprocedure(signature) IS NOT NULL AS present,
       has_function_privilege('anon', to_regprocedure(signature), 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', to_regprocedure(signature), 'EXECUTE') AS authenticated_execute,
       has_function_privilege('service_role', to_regprocedure(signature), 'EXECUTE') AS service_execute
FROM expected
ORDER BY signature;

-- Detect schema drift that could hide personal data or bypass an archive guard.
SELECT t.table_name, t.column_name, t.data_type
FROM information_schema.columns t
WHERE t.table_schema = 'public'
  AND t.table_name IN (
    'players', 'profiles', 'matches', 'teams', 'innings', 'notifications', 'user_devices'
  )
  AND (t.data_type IN ('json', 'jsonb', 'text', 'character varying')
       OR right(t.column_name, 3) = '_id')
ORDER BY t.table_name, t.ordinal_position;

-- Final compatibility summary (read-only). Before migration, the deletion
-- objects and player privacy column may be absent. After all 18 candidate
-- migrations the required flags should be true, legacy_phone_index should
-- be false, and duplicate_canonical_profiles should be zero.
SELECT
  to_regclass('turfscore_deletion.jobs') IS NOT NULL AS deletion_jobs,
  to_regclass('turfscore_deletion.revoked_identities') IS NOT NULL AS identity_fence,
  to_regprocedure('public.clean_account_deletion_with_profile(uuid)') IS NOT NULL AS firebase_only_wrapper_dependency,
  to_regprocedure('public.find_registered_player_by_phone_rpc(text)') IS NOT NULL AS registered_lookup,
  to_regprocedure('public.reconcile_my_historical_players_rpc()') IS NOT NULL AS historical_reconciliation,
  to_regprocedure('public.get_participant_scorecard_directory_rpc(uuid[])') IS NOT NULL AS participant_directory,
  to_regclass('public.idx_players_one_canonical_per_profile') IS NOT NULL AS canonical_index,
  to_regclass('public.uq_players_phone_normalized') IS NOT NULL AS legacy_phone_index,
  EXISTS (SELECT FROM information_schema.columns
          WHERE table_schema='public' AND table_name='players'
            AND column_name='identity_privacy') AS player_privacy_column,
  (SELECT count(*) FROM (
    SELECT claimed_by_profile_id FROM public.players
    WHERE claimed_by_profile_id IS NOT NULL AND deleted_at IS NULL
    GROUP BY claimed_by_profile_id HAVING count(*) > 1
  ) duplicates) AS duplicate_canonical_profiles;
