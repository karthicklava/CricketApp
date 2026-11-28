-- ============================================================================
-- MILESTONE 8: CANONICAL PLAYER IDENTITY & REGISTERED PLAYER LOOKUP RPC
-- Enforces:
-- 1. One canonical player per registered profile
-- 2. Secure phone lookup for adding registered players to teams without RLS bypass
-- ============================================================================

-- 1. Ensure unique constraint on claimed canonical player per profile
CREATE UNIQUE INDEX IF NOT EXISTS idx_players_canonical_profile_unique 
ON public.players (claimed_by_profile_id) 
WHERE claimed_by_profile_id IS NOT NULL AND deleted_at IS NULL;

-- 2. Enhanced bootstrap RPC that ensures canonical player existence
CREATE OR REPLACE FUNCTION public.bootstrap_user_profile_rpc(
    p_display_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_firebase_uid TEXT;
    v_profile_id UUID;
    v_phone TEXT;
    v_player_id UUID;
BEGIN
    -- Require verified JWT claim 'sub' (zero client identity spoofing)
    v_firebase_uid := public.current_firebase_uid();

    IF v_firebase_uid IS NULL OR v_firebase_uid = '' THEN
        RAISE EXCEPTION 'Unauthenticated request: Invalid or missing Firebase JWT identity';
    END IF;

    -- Extract phone directly from verified JWT claims
    v_phone := COALESCE(
        current_setting('request.jwt.claims', true)::jsonb->>'phone_number',
        ''
    );

    SELECT id INTO v_profile_id
    FROM public.profiles
    WHERE firebase_uid = v_firebase_uid AND deleted_at IS NULL;

    IF v_profile_id IS NULL THEN
        INSERT INTO public.profiles (id, firebase_uid, phone_normalized, display_name)
        VALUES (gen_random_uuid(), v_firebase_uid, v_phone, p_display_name)
        ON CONFLICT (firebase_uid) DO UPDATE
        SET phone_normalized = CASE WHEN EXCLUDED.phone_normalized <> '' THEN EXCLUDED.phone_normalized ELSE public.profiles.phone_normalized END,
            display_name = COALESCE(EXCLUDED.display_name, public.profiles.display_name),
            updated_at = NOW()
        RETURNING id INTO v_profile_id;
    ELSE
        UPDATE public.profiles
        SET phone_normalized = CASE WHEN v_phone <> '' THEN v_phone ELSE phone_normalized END,
            display_name = COALESCE(p_display_name, display_name),
            updated_at = NOW()
        WHERE id = v_profile_id;
    END IF;

    -- Guarantee exactly ONE canonical player record for this profile
    SELECT id INTO v_player_id
    FROM public.players
    WHERE claimed_by_profile_id = v_profile_id AND deleted_at IS NULL
    LIMIT 1;

    IF v_player_id IS NULL THEN
        INSERT INTO public.players (
            id,
            display_name,
            phone_normalized,
            claimed_by_profile_id,
            created_by_profile_id,
            role,
            batting_style,
            bowling_style
        )
        VALUES (
            gen_random_uuid(),
            COALESCE(p_display_name, 'Player'),
            v_phone,
            v_profile_id,
            v_profile_id,
            'allRounder',
            'notSet',
            'notSet'
        )
        RETURNING id INTO v_player_id;
    ELSE
        UPDATE public.players
        SET display_name = COALESCE(p_display_name, display_name),
            phone_normalized = CASE WHEN v_phone <> '' THEN v_phone ELSE phone_normalized END,
            updated_at = NOW()
        WHERE id = v_player_id;
    END IF;

    RETURN jsonb_build_object(
        'profile_id', v_profile_id,
        'firebase_uid', v_firebase_uid,
        'phone_normalized', v_phone,
        'player_id', v_player_id
    );
END;
$$;

-- 3. Secure Phone Lookup RPC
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
BEGIN
    v_caller_uid := public.current_firebase_uid();
    IF v_caller_uid IS NULL OR v_caller_uid = '' THEN
        RAISE EXCEPTION 'Unauthenticated request: Invalid or missing Firebase JWT identity';
    END IF;

    IF p_phone_normalized IS NULL OR trim(p_phone_normalized) = '' THEN
        RETURN jsonb_build_object('found', false, 'reason', 'Invalid phone number');
    END IF;

    v_phone := trim(p_phone_normalized);

    -- Find canonical player claimed by or matching this registered profile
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
    WHERE (p.phone_normalized = v_phone OR pr.phone_normalized = v_phone)
      AND p.deleted_at IS NULL
      AND pr.deleted_at IS NULL
    LIMIT 1;

    IF v_player.player_id IS NULL THEN
        -- Check if profile exists directly and link canonical player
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
        WHERE pr.phone_normalized = v_phone AND pr.deleted_at IS NULL
        LIMIT 1;
    END IF;

    IF v_player.display_name IS NULL OR v_player.player_id IS NULL THEN
        RETURN jsonb_build_object('found', false);
    END IF;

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

-- 4. Permissions
REVOKE EXECUTE ON FUNCTION public.find_registered_player_by_phone_rpc(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.find_registered_player_by_phone_rpc(TEXT) TO authenticated, service_role;
