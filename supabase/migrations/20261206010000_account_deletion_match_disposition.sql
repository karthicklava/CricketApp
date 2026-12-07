BEGIN;

-- Internal planning query for a trusted deletion worker. Evaluate inside the
-- eventual cleanup transaction, after fencing the owner and locking dependencies.
CREATE SCHEMA IF NOT EXISTS turfscore_deletion;
REVOKE ALL ON SCHEMA turfscore_deletion FROM PUBLIC, anon, authenticated;

CREATE FUNCTION turfscore_deletion.owned_match_dispositions(
  deleting_profile uuid
)
RETURNS TABLE(match_id uuid, disposition text)
LANGUAGE sql STABLE STRICT SECURITY INVOKER SET search_path = ''
AS $$
  WITH decisions AS (
    SELECT m.id,
      m.status = 'completed' AND m.deleted_at IS NULL AND EXISTS (
        SELECT FROM public.match_players mp
        JOIN public.players p ON p.id = mp.player_id AND p.deleted_at IS NULL
        LEFT JOIN public.historical_player_links link
          ON link.historical_player_id = p.id AND p.claimed_by_profile_id IS NULL
          AND link.verified_phone = p.phone_normalized
        JOIN public.players canonical
          ON canonical.id = coalesce(link.canonical_player_id, p.id)
          AND canonical.deleted_at IS NULL
        JOIN public.profiles pr ON pr.id = canonical.claimed_by_profile_id
          AND pr.deleted_at IS NULL AND pr.id <> deleting_profile
        WHERE mp.match_id = m.id AND mp.is_playing_xi AND mp.deleted_at IS NULL
          AND mp.team_id IN (m.team1_id, m.team2_id)
          AND nullif(pr.firebase_uid, '') IS NOT NULL
          AND pr.phone_normalized ~ '^[+][1-9][0-9]{7,14}$'
          AND (nullif(canonical.phone_normalized, '') IS NULL
               OR canonical.phone_normalized = pr.phone_normalized)
          AND (link.historical_player_id IS NULL OR link.verified_phone = pr.phone_normalized)
      ) AS keep
    FROM public.matches m WHERE m.created_by_profile_id = deleting_profile
  )
  SELECT id, CASE WHEN keep THEN 'archive' ELSE 'delete' END
  FROM decisions
$$;
REVOKE ALL ON FUNCTION turfscore_deletion.owned_match_dispositions(uuid)
  FROM PUBLIC, anon, authenticated;
COMMIT;
