-- ============================================================================
-- TurfScore Milestone 3: Identity, Player Claiming & Supabase Backend Migration
-- Firebase Authentication ONLY - Supabase Auth (auth.users) is NOT used.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- Function to handle updated_at timestamps
CREATE OR REPLACE FUNCTION public.handle_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 1. TABLE: profiles
-- Application Accounts (mapped to Firebase UID and verified phone)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    firebase_uid TEXT NOT NULL UNIQUE,
    phone_normalized TEXT NOT NULL UNIQUE,
    display_name TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Trigger for profiles.updated_at
DROP TRIGGER IF EXISTS set_profiles_updated_at ON public.profiles;
CREATE TRIGGER set_profiles_updated_at
    BEFORE UPDATE ON public.profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 2. TABLE: players
-- Cricket Participants (Can exist prior to registration & be claimed later)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.players (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    display_name TEXT NOT NULL,
    phone_normalized TEXT,
    claimed_by_profile_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_by_profile_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    role TEXT NOT NULL DEFAULT 'allRounder',
    batting_style TEXT NOT NULL DEFAULT 'notSet',
    bowling_style TEXT NOT NULL DEFAULT 'notSet',
    jersey_number TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- PARTIAL UNIQUE INDEX: Exactly ONE canonical player record per phone number
CREATE UNIQUE INDEX IF NOT EXISTS idx_players_phone_normalized_unique
    ON public.players(phone_normalized)
    WHERE phone_normalized IS NOT NULL;

-- Trigger for players.updated_at
DROP TRIGGER IF EXISTS set_players_updated_at ON public.players;
CREATE TRIGGER set_players_updated_at
    BEFORE UPDATE ON public.players
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 3. TABLE: teams
-- Cloud teams preserving SQLite team concepts & owner tracking
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.teams (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,
    short_name TEXT NOT NULL,
    logo_url TEXT,
    city TEXT,
    color TEXT,
    default_captain_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    owner_profile_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Trigger for teams.updated_at
DROP TRIGGER IF EXISTS set_teams_updated_at ON public.teams;
CREATE TRIGGER set_teams_updated_at
    BEFORE UPDATE ON public.teams
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 4. TABLE: team_players
-- Structured relational junction table between teams and players
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.team_players (
    team_id UUID NOT NULL REFERENCES public.teams(id) ON DELETE CASCADE,
    player_id UUID NOT NULL REFERENCES public.players(id) ON DELETE CASCADE,
    role_in_team TEXT NOT NULL DEFAULT 'allRounder',
    is_captain BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    PRIMARY KEY (team_id, player_id)
);

-- ============================================================================
-- INDEXES FOR LOOKUPS
-- ============================================================================
CREATE INDEX IF NOT EXISTS idx_players_claimed_by_profile ON public.players(claimed_by_profile_id);
CREATE INDEX IF NOT EXISTS idx_players_created_by_profile ON public.players(created_by_profile_id);
CREATE INDEX IF NOT EXISTS idx_teams_owner_profile ON public.teams(owner_profile_id);
CREATE INDEX IF NOT EXISTS idx_team_players_team ON public.team_players(team_id);
CREATE INDEX IF NOT EXISTS idx_team_players_player ON public.team_players(player_id);

-- ============================================================================
-- ATOMIC IDENTITY SYNC & PLAYER CLAIMING RPC PROCEDURE
-- ============================================================================
CREATE OR REPLACE FUNCTION public.sync_user_identity_rpc(
    p_firebase_uid TEXT,
    p_phone_normalized TEXT,
    p_display_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_profile_id UUID;
    v_player_id UUID;
    v_existing_claimed_profile UUID;
    v_is_claimed BOOLEAN := FALSE;
    v_conflict_message TEXT := NULL;
BEGIN
    -- 1. Upsert Profile record by firebase_uid
    SELECT id INTO v_profile_id
    FROM public.profiles
    WHERE firebase_uid = p_firebase_uid;

    IF v_profile_id IS NULL THEN
        INSERT INTO public.profiles (id, firebase_uid, phone_normalized, display_name)
        VALUES (gen_random_uuid(), p_firebase_uid, p_phone_normalized, p_display_name)
        ON CONFLICT (firebase_uid) DO UPDATE
        SET phone_normalized = EXCLUDED.phone_normalized,
            display_name = COALESCE(EXCLUDED.display_name, public.profiles.display_name),
            updated_at = NOW()
        RETURNING id INTO v_profile_id;
    ELSE
        UPDATE public.profiles
        SET phone_normalized = p_phone_normalized,
            display_name = COALESCE(p_display_name, display_name),
            updated_at = NOW()
        WHERE id = v_profile_id;
    END IF;

    -- 2. Search for existing player by phone_normalized
    SELECT id, claimed_by_profile_id INTO v_player_id, v_existing_claimed_profile
    FROM public.players
    WHERE phone_normalized = p_phone_normalized;

    IF v_player_id IS NOT NULL THEN
        -- CASE A: Player exists & unclaimed -> Claim the player!
        IF v_existing_claimed_profile IS NULL THEN
            UPDATE public.players
            SET claimed_by_profile_id = v_profile_id,
                updated_at = NOW()
            WHERE id = v_player_id;
            v_is_claimed := TRUE;
        -- CASE B: Player exists & claimed by SAME profile -> Idempotent success
        ELSIF v_existing_claimed_profile = v_profile_id THEN
            v_is_claimed := TRUE;
        -- CASE D: Player exists & claimed by ANOTHER profile -> Conflict!
        ELSE
            v_conflict_message := 'This mobile number is already associated with another TurfScore player.';
        END IF;
    ELSE
        -- CASE C: No player exists -> Create new canonical player linked to this profile
        INSERT INTO public.players (
            id, display_name, phone_normalized, claimed_by_profile_id, created_by_profile_id
        )
        VALUES (
            gen_random_uuid(),
            COALESCE(p_display_name, 'Player'),
            p_phone_normalized,
            v_profile_id,
            v_profile_id
        )
        RETURNING id INTO v_player_id;
        v_is_claimed := TRUE;
    END IF;

    RETURN jsonb_build_object(
        'profile_id', v_profile_id,
        'player_id', v_player_id,
        'firebase_uid', p_firebase_uid,
        'phone_normalized', p_phone_normalized,
        'is_claimed', v_is_claimed,
        'conflict_error', v_conflict_message
    );
END;
$$;
