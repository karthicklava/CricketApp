-- ============================================================================
-- TurfScore - Milestone 9: Enhanced Phone Lookup & Identity Hardening
-- ============================================================================

-- 1. Enhanced Secure Phone Lookup RPC
-- Supports self-lookup and searches canonical players by full E.164 phone or local 10-digit phone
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
    v_caller_uid := public.current_firebase_uid();
    IF v_caller_uid IS NULL OR v_caller_uid = '' THEN
        RAISE EXCEPTION 'Unauthenticated request: Invalid or missing Firebase JWT identity';
    END IF;

    IF p_phone_normalized IS NULL OR trim(p_phone_normalized) = '' THEN
        RETURN jsonb_build_object('found', false, 'reason', 'Invalid phone number');
    END IF;

    v_phone := trim(p_phone_normalized);
    -- Strip non-digit characters to get pure digits for robust comparison
    v_clean_phone := regexp_replace(v_phone, '[^0-9]', '', 'g');
    v_last10 := CASE 
        WHEN length(v_clean_phone) >= 10 THEN right(v_clean_phone, 10)
        ELSE v_clean_phone
    END;

    -- 1. Find canonical player claimed by or matching this registered profile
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

    -- 2. Fallback: check profile directly if canonical player link was just created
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

-- 2. Hardened bootstrap_user_profile_rpc: Ignore guest placeholder names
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
    v_existing_name TEXT;
    v_final_name TEXT;
BEGIN
    v_firebase_uid := public.current_firebase_uid();
    IF v_firebase_uid IS NULL OR v_firebase_uid = '' THEN
        RAISE EXCEPTION 'Unauthenticated request: Invalid or missing Firebase JWT identity';
    END IF;

    v_phone := COALESCE(
        current_setting('request.jwt.claims', true)::jsonb->>'phone_number',
        ''
    );

    SELECT id, display_name INTO v_profile_id, v_existing_name
    FROM public.profiles
    WHERE firebase_uid = v_firebase_uid AND deleted_at IS NULL;

    -- Determine canonical immutable name (ignore guest placeholders)
    IF v_existing_name IS NOT NULL AND v_existing_name <> '' 
       AND v_existing_name <> 'TurfScore Player' 
       AND v_existing_name <> 'Guest Scorer'
       AND v_existing_name <> 'Guest User'
       AND v_existing_name <> 'Player' THEN
        v_final_name := v_existing_name;
    ELSE
        -- If incoming display name is also a placeholder, ignore it
        IF p_display_name IS NOT NULL AND TRIM(p_display_name) <> ''
           AND TRIM(p_display_name) <> 'TurfScore Player'
           AND TRIM(p_display_name) <> 'Guest Scorer'
           AND TRIM(p_display_name) <> 'Guest User'
           AND TRIM(p_display_name) <> 'Player' THEN
            v_final_name := TRIM(p_display_name);
        ELSE
            v_final_name := COALESCE(NULLIF(v_existing_name, ''), 'TurfScore Player');
        END IF;
    END IF;

    IF v_profile_id IS NULL THEN
        INSERT INTO public.profiles (id, firebase_uid, phone_normalized, display_name)
        VALUES (gen_random_uuid(), v_firebase_uid, v_phone, v_final_name)
        ON CONFLICT (firebase_uid) DO UPDATE
        SET phone_normalized = CASE WHEN EXCLUDED.phone_normalized <> '' THEN EXCLUDED.phone_normalized ELSE public.profiles.phone_normalized END,
            display_name = CASE 
                WHEN public.profiles.display_name IS NOT NULL 
                     AND public.profiles.display_name <> '' 
                     AND public.profiles.display_name <> 'TurfScore Player' 
                     AND public.profiles.display_name <> 'Guest Scorer'
                     AND public.profiles.display_name <> 'Guest User'
                     AND public.profiles.display_name <> 'Player' THEN public.profiles.display_name
                ELSE COALESCE(EXCLUDED.display_name, public.profiles.display_name)
            END,
            updated_at = NOW()
        RETURNING id INTO v_profile_id;
    ELSE
        UPDATE public.profiles
        SET phone_normalized = CASE WHEN v_phone <> '' THEN v_phone ELSE phone_normalized END,
            display_name = CASE 
                WHEN display_name IS NOT NULL 
                     AND display_name <> '' 
                     AND display_name <> 'TurfScore Player' 
                     AND display_name <> 'Guest Scorer'
                     AND display_name <> 'Guest User'
                     AND display_name <> 'Player' THEN display_name
                ELSE COALESCE(v_final_name, display_name)
            END,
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
            COALESCE(v_final_name, 'Player'),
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
        SET display_name = CASE 
                WHEN display_name IS NOT NULL 
                     AND display_name <> '' 
                     AND display_name <> 'TurfScore Player' 
                     AND display_name <> 'Guest Scorer'
                     AND display_name <> 'Guest User'
                     AND display_name <> 'Player' THEN display_name
                ELSE COALESCE(v_final_name, display_name)
            END,
            phone_normalized = CASE WHEN v_phone <> '' THEN v_phone ELSE phone_normalized END,
            updated_at = NOW()
        WHERE id = v_player_id;
    END IF;

    RETURN jsonb_build_object(
        'profile_id', v_profile_id,
        'firebase_uid', v_firebase_uid,
        'display_name', v_final_name,
        'phone_normalized', v_phone,
        'player_id', v_player_id
    );
END;
$$;

-- 3. Permissions
REVOKE EXECUTE ON FUNCTION public.find_registered_player_by_phone_rpc(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.find_registered_player_by_phone_rpc(TEXT) TO authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.bootstrap_user_profile_rpc(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bootstrap_user_profile_rpc(TEXT) TO authenticated, service_role;
