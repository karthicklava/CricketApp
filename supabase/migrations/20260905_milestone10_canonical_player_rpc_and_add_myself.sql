-- ============================================================================
-- TurfScore - Milestone 10: Canonical Player RPC, PostgREST Schema Reload & Add Myself
-- ============================================================================

-- 1. Ensure Unique Indexes for Canonical Player & Team Membership
CREATE UNIQUE INDEX IF NOT EXISTS idx_players_one_canonical_per_profile
ON public.players (claimed_by_profile_id)
WHERE claimed_by_profile_id IS NOT NULL AND deleted_at IS NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_team_players_unique_membership
ON public.team_players (team_id, player_id);

-- 2. Secure Registered Player Phone Lookup RPC
-- Signature: public.find_registered_player_by_phone_rpc(p_phone_normalized TEXT)
-- Handles self-lookup and searches canonical players across profiles and players tables
DROP FUNCTION IF EXISTS public.find_registered_player_by_phone_rpc(TEXT);

CREATE OR REPLACE FUNCTION public.find_registered_player_by_phone_rpc(
    p_phone_normalized TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_caller_uid TEXT;
    v_player RECORD;
    v_phone TEXT;
    v_clean_phone TEXT;
    v_last10 TEXT;
BEGIN
    -- Verify caller has a valid Firebase JWT identity
    v_caller_uid := public.current_firebase_uid();
    IF v_caller_uid IS NULL OR v_caller_uid = '' THEN
        RAISE EXCEPTION 'Unauthenticated request: Invalid or missing Firebase JWT identity';
    END IF;

    IF p_phone_normalized IS NULL OR trim(p_phone_normalized) = '' THEN
        RETURN jsonb_build_object('found', false, 'reason', 'Invalid phone number');
    END IF;

    v_phone := trim(p_phone_normalized);
    -- Extract digits for 10-digit suffix matching (e.g. +919677077468 -> 9677077468)
    v_clean_phone := regexp_replace(v_phone, '[^0-9]', '', 'g');
    v_last10 := CASE 
        WHEN length(v_clean_phone) >= 10 THEN right(v_clean_phone, 10)
        ELSE v_clean_phone
    END;

    -- Step 1: Find canonical player claimed by a registered profile
    SELECT 
        p.id as player_id, 
        p.display_name, 
        p.role, 
        p.batting_style, 
        p.bowling_style, 
        p.jersey_number
    INTO v_player
    FROM public.players p
    JOIN public.profiles pr ON pr.id = p.claimed_by_profile_id
    WHERE (
        p.phone_normalized = v_phone 
        OR pr.phone_normalized = v_phone
        OR (length(v_last10) = 10 AND (
            right(regexp_replace(COALESCE(p.phone_normalized, ''), '[^0-9]', '', 'g'), 10) = v_last10
            OR right(regexp_replace(COALESCE(pr.phone_normalized, ''), '[^0-9]', '', 'g'), 10) = v_last10
        ))
    )
      AND p.deleted_at IS NULL
      AND pr.deleted_at IS NULL
    LIMIT 1;

    -- Step 2: Fallback: Check registered profile directly if player row is being linked
    IF v_player.player_id IS NULL THEN
        SELECT 
            p.id as player_id, 
            pr.display_name, 
            COALESCE(p.role, 'allRounder') as role, 
            COALESCE(p.batting_style, 'notSet') as batting_style, 
            COALESCE(p.bowling_style, 'notSet') as bowling_style, 
            p.jersey_number
        INTO v_player
        FROM public.profiles pr
        LEFT JOIN public.players p ON p.claimed_by_profile_id = pr.id AND p.deleted_at IS NULL
        WHERE (
            pr.phone_normalized = v_phone
            OR (length(v_last10) = 10 AND right(regexp_replace(COALESCE(pr.phone_normalized, ''), '[^0-9]', '', 'g'), 10) = v_last10)
        )
          AND pr.deleted_at IS NULL
        LIMIT 1;
    END IF;

    -- Return not found if no profile / canonical player matched
    IF v_player.display_name IS NULL OR v_player.player_id IS NULL THEN
        RETURN jsonb_build_object('found', false);
    END IF;

    -- Return strictly minimal sanitized data required for team roster
    RETURN jsonb_build_object(
        'found', true,
        'player_id', v_player.player_id,
        'display_name', v_player.display_name,
        'role', v_player.role,
        'batting_style', v_player.batting_style,
        'bowling_style', v_player.bowling_style,
        'jersey_number', v_player.jersey_number
    );
END;
$$;

-- 3. Permissions & PostgREST Exposure
-- Grant execute permissions so PostgREST schema cache exposes the function
GRANT EXECUTE ON FUNCTION public.find_registered_player_by_phone_rpc(TEXT) TO authenticated, anon, service_role;

-- 4. Reload PostgREST Schema Cache
NOTIFY pgrst, 'reload schema';
