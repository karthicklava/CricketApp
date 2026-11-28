-- ============================================================================
-- MILESTONE 8.1: IMMUTABLE CANONICAL PLAYER IDENTITY & PROFILE NAME PROTECTION
-- Enforces:
-- 1. One permanent, immutable display name for canonical registered players
-- 2. Database triggers on public.players and public.profiles preventing tampering
-- 3. Idempotent bootstrap and sync RPCs that preserve permanent identity
-- ============================================================================

-- 1. Trigger to prevent changing canonical registered player display name
CREATE OR REPLACE FUNCTION public.prevent_canonical_player_name_tampering()
RETURNS TRIGGER AS $$
BEGIN
    -- Only protect claimed canonical players with established names
    IF OLD.claimed_by_profile_id IS NOT NULL 
       AND OLD.display_name IS NOT NULL 
       AND OLD.display_name <> '' 
       AND OLD.display_name <> 'TurfScore Player'
       AND OLD.display_name <> 'Guest Scorer'
       AND NEW.display_name IS DISTINCT FROM OLD.display_name THEN
        RAISE EXCEPTION 'Canonical registered player name is permanent and cannot be modified (player_id: %, current_name: %, attempted_name: %)',
            OLD.id, OLD.display_name, NEW.display_name;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

DROP TRIGGER IF EXISTS trg_prevent_canonical_player_name_tampering ON public.players;
CREATE TRIGGER trg_prevent_canonical_player_name_tampering
    BEFORE UPDATE ON public.players
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_canonical_player_name_tampering();

-- 2. Trigger to prevent changing registered user profile display name
CREATE OR REPLACE FUNCTION public.prevent_profile_display_name_tampering()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.display_name IS NOT NULL 
       AND OLD.display_name <> '' 
       AND OLD.display_name <> 'TurfScore Player'
       AND OLD.display_name <> 'Guest Scorer'
       AND NEW.display_name IS DISTINCT FROM OLD.display_name THEN
        RAISE EXCEPTION 'Registered user profile name is permanent and cannot be modified (profile_id: %, current_name: %, attempted_name: %)',
            OLD.id, OLD.display_name, NEW.display_name;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

DROP TRIGGER IF EXISTS trg_prevent_profile_display_name_tampering ON public.profiles;
CREATE TRIGGER trg_prevent_profile_display_name_tampering
    BEFORE UPDATE ON public.profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_profile_display_name_tampering();

-- 3. Hardened bootstrap_user_profile_rpc that preserves permanent identity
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

    SELECT id, display_name INTO v_profile_id, v_existing_name
    FROM public.profiles
    WHERE firebase_uid = v_firebase_uid AND deleted_at IS NULL;

    -- Determine canonical immutable name
    IF v_existing_name IS NOT NULL AND v_existing_name <> '' AND v_existing_name <> 'TurfScore Player' AND v_existing_name <> 'Guest Scorer' THEN
        v_final_name := v_existing_name;
    ELSE
        v_final_name := NULLIF(TRIM(p_display_name), '');
    END IF;

    IF v_profile_id IS NULL THEN
        INSERT INTO public.profiles (id, firebase_uid, phone_normalized, display_name)
        VALUES (gen_random_uuid(), v_firebase_uid, v_phone, v_final_name)
        ON CONFLICT (firebase_uid) DO UPDATE
        SET phone_normalized = CASE WHEN EXCLUDED.phone_normalized <> '' THEN EXCLUDED.phone_normalized ELSE public.profiles.phone_normalized END,
            display_name = CASE 
                WHEN public.profiles.display_name IS NOT NULL AND public.profiles.display_name <> '' AND public.profiles.display_name <> 'TurfScore Player' AND public.profiles.display_name <> 'Guest Scorer' THEN public.profiles.display_name
                ELSE COALESCE(EXCLUDED.display_name, public.profiles.display_name)
            END,
            updated_at = NOW()
        RETURNING id INTO v_profile_id;
    ELSE
        UPDATE public.profiles
        SET phone_normalized = CASE WHEN v_phone <> '' THEN v_phone ELSE phone_normalized END,
            display_name = CASE 
                WHEN display_name IS NOT NULL AND display_name <> '' AND display_name <> 'TurfScore Player' AND display_name <> 'Guest Scorer' THEN display_name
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
        SET phone_normalized = CASE WHEN v_phone <> '' THEN v_phone ELSE phone_normalized END,
            display_name = CASE 
                WHEN display_name IS NOT NULL AND display_name <> '' AND display_name <> 'TurfScore Player' AND display_name <> 'Guest Scorer' AND display_name <> 'Player' THEN display_name
                ELSE COALESCE(v_final_name, display_name)
            END,
            updated_at = NOW()
        WHERE id = v_player_id;
    END IF;

    RETURN jsonb_build_object(
        'profile_id', v_profile_id,
        'firebase_uid', v_firebase_uid,
        'phone_normalized', v_phone,
        'player_id', v_player_id,
        'display_name', v_final_name
    );
END;
$$;
