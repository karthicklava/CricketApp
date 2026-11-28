-- ============================================================================
-- TurfScore Master Supabase Schema Setup Script
-- Creates: profiles, players, teams, team_players, matches, deliveries
-- Includes: Triggers, Indexes, sync_user_identity_rpc, and permissions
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
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    firebase_uid TEXT NOT NULL UNIQUE,
    phone_normalized TEXT NOT NULL UNIQUE,
    display_name TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

DROP TRIGGER IF EXISTS set_profiles_updated_at ON public.profiles;
CREATE TRIGGER set_profiles_updated_at
    BEFORE UPDATE ON public.profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 2. TABLE: players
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

CREATE UNIQUE INDEX IF NOT EXISTS idx_players_phone_normalized_unique
    ON public.players(phone_normalized)
    WHERE phone_normalized IS NOT NULL;

DROP TRIGGER IF EXISTS set_players_updated_at ON public.players;
CREATE TRIGGER set_players_updated_at
    BEFORE UPDATE ON public.players
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 3. TABLE: teams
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

DROP TRIGGER IF EXISTS set_teams_updated_at ON public.teams;
CREATE TRIGGER set_teams_updated_at
    BEFORE UPDATE ON public.teams
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 4. TABLE: team_players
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
-- 5. TABLE: matches
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.matches (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    match_name TEXT,
    tournament_id UUID,
    team1_id UUID REFERENCES public.teams(id) ON DELETE CASCADE,
    team2_id UUID REFERENCES public.teams(id) ON DELETE CASCADE,
    format TEXT NOT NULL DEFAULT 't20',
    total_overs INT,
    balls_per_over INT DEFAULT 6,
    venue_name TEXT,
    status TEXT NOT NULL DEFAULT 'draft',
    created_by_profile_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    winner_team_id UUID REFERENCES public.teams(id) ON DELETE SET NULL,
    result_text TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

DROP TRIGGER IF EXISTS set_matches_updated_at ON public.matches;
CREATE TRIGGER set_matches_updated_at
    BEFORE UPDATE ON public.matches
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 6. TABLE: deliveries
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.deliveries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    match_id UUID NOT NULL REFERENCES public.matches(id) ON DELETE CASCADE,
    innings_id TEXT NOT NULL,
    over_number INT NOT NULL,
    ball_number INT NOT NULL,
    striker_id UUID REFERENCES public.players(id) ON DELETE CASCADE,
    non_striker_id UUID REFERENCES public.players(id) ON DELETE CASCADE,
    bowler_id UUID REFERENCES public.players(id) ON DELETE CASCADE,
    runs_batter INT NOT NULL DEFAULT 0,
    extras_type TEXT NOT NULL DEFAULT 'none',
    extras_runs INT NOT NULL DEFAULT 0,
    is_legal BOOLEAN NOT NULL DEFAULT TRUE,
    is_boundary_four BOOLEAN NOT NULL DEFAULT FALSE,
    is_boundary_six BOOLEAN NOT NULL DEFAULT FALSE,
    wicket_type TEXT,
    dismissed_player_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    fielder_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- INDEXES
-- ============================================================================
CREATE INDEX IF NOT EXISTS idx_players_claimed_by_profile ON public.players(claimed_by_profile_id);
CREATE INDEX IF NOT EXISTS idx_players_created_by_profile ON public.players(created_by_profile_id);
CREATE INDEX IF NOT EXISTS idx_teams_owner_profile ON public.teams(owner_profile_id);
CREATE INDEX IF NOT EXISTS idx_team_players_team ON public.team_players(team_id);
CREATE INDEX IF NOT EXISTS idx_team_players_player ON public.team_players(player_id);
CREATE INDEX IF NOT EXISTS idx_matches_created_by_profile ON public.matches(created_by_profile_id);
CREATE INDEX IF NOT EXISTS idx_deliveries_match ON public.deliveries(match_id);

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

    SELECT id, claimed_by_profile_id INTO v_player_id, v_existing_claimed_profile
    FROM public.players
    WHERE phone_normalized = p_phone_normalized;

    IF v_player_id IS NOT NULL THEN
        IF v_existing_claimed_profile IS NULL THEN
            UPDATE public.players
            SET claimed_by_profile_id = v_profile_id,
                updated_at = NOW()
            WHERE id = v_player_id;
            v_is_claimed := TRUE;
        ELSIF v_existing_claimed_profile = v_profile_id THEN
            v_is_claimed := TRUE;
        ELSE
            v_conflict_message := 'This mobile number is already associated with another TurfScore player.';
        END IF;
    ELSE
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

-- Grant API access permissions
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated, service_role;
