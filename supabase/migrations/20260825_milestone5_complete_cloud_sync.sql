-- ============================================================================
-- TurfScore Milestone 5: Complete Offline-First Cloud Sync, RLS & Tombstones
-- Tables: profiles, players, teams, team_players, matches, innings, match_players, deliveries
-- Includes: RLS Policies, Indexes, Triggers, sync_user_identity_rpc, and permissions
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
-- Maps primary key to Firebase UID and verified phone
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    firebase_uid TEXT NOT NULL UNIQUE,
    phone_normalized TEXT NOT NULL UNIQUE,
    display_name TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

DROP TRIGGER IF EXISTS set_profiles_updated_at ON public.profiles;
CREATE TRIGGER set_profiles_updated_at
    BEFORE UPDATE ON public.profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 2. TABLE: players
-- Independent cricket players (can exist before registration & claimed via phone)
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
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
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
-- Cloud teams with owner tracking and metadata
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
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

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
    deleted_at TIMESTAMPTZ,
    PRIMARY KEY (team_id, player_id)
);

-- ============================================================================
-- 5. TABLE: matches
-- Complete match metadata preserving format, toss, scores, and status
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
    max_overs_per_bowler INT,
    allow_consecutive_overs BOOLEAN,
    venue_name TEXT,
    toss_winner_team_id UUID REFERENCES public.teams(id) ON DELETE SET NULL,
    toss_decision TEXT,
    toss_calling_team_id UUID REFERENCES public.teams(id) ON DELETE SET NULL,
    toss_call TEXT,
    coin_result TEXT,
    team_a_captain_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    team_b_captain_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    team_a_wicketkeeper_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    team_b_wicketkeeper_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    status TEXT NOT NULL DEFAULT 'draft',
    created_by_profile_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    winner_team_id UUID REFERENCES public.teams(id) ON DELETE SET NULL,
    loser_team_id UUID REFERENCES public.teams(id) ON DELETE SET NULL,
    result_type TEXT,
    result_text TEXT,
    ended_manually BOOLEAN DEFAULT FALSE,
    end_reason_code TEXT,
    end_reason_text TEXT,
    end_note TEXT,
    ended_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

DROP TRIGGER IF EXISTS set_matches_updated_at ON public.matches;
CREATE TRIGGER set_matches_updated_at
    BEFORE UPDATE ON public.matches
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 6. TABLE: innings
-- Innings breakdown per match
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.innings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    match_id UUID NOT NULL REFERENCES public.matches(id) ON DELETE CASCADE,
    innings_number INT NOT NULL,
    batting_team_id UUID REFERENCES public.teams(id) ON DELETE CASCADE,
    bowling_team_id UUID REFERENCES public.teams(id) ON DELETE CASCADE,
    total_runs INT NOT NULL DEFAULT 0,
    total_wickets INT NOT NULL DEFAULT 0,
    total_overs DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    status TEXT NOT NULL DEFAULT 'in_progress',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

DROP TRIGGER IF EXISTS set_innings_updated_at ON public.innings;
CREATE TRIGGER set_innings_updated_at
    BEFORE UPDATE ON public.innings
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 7. TABLE: match_players
-- Playing XI / Squad members per match
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.match_players (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    match_id UUID NOT NULL REFERENCES public.matches(id) ON DELETE CASCADE,
    player_id UUID NOT NULL REFERENCES public.players(id) ON DELETE CASCADE,
    team_id UUID NOT NULL REFERENCES public.teams(id) ON DELETE CASCADE,
    is_playing_xi BOOLEAN NOT NULL DEFAULT TRUE,
    is_captain BOOLEAN NOT NULL DEFAULT FALSE,
    is_wicket_keeper BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ,
    CONSTRAINT unique_match_player UNIQUE (match_id, player_id)
);

-- ============================================================================
-- 8. TABLE: deliveries
-- Ball-by-ball scoring events
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.deliveries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    match_id UUID NOT NULL REFERENCES public.matches(id) ON DELETE CASCADE,
    innings_id TEXT NOT NULL,
    over_number INT NOT NULL,
    ball_number INT NOT NULL,
    event_sequence INT DEFAULT 1,
    sequence_in_over INT DEFAULT 1,
    striker_id UUID REFERENCES public.players(id) ON DELETE CASCADE,
    non_striker_id UUID REFERENCES public.players(id) ON DELETE CASCADE,
    bowler_id UUID REFERENCES public.players(id) ON DELETE CASCADE,
    runs_batter INT NOT NULL DEFAULT 0,
    extras_type TEXT NOT NULL DEFAULT 'none',
    extras_runs INT NOT NULL DEFAULT 0,
    wide_runs INT NOT NULL DEFAULT 0,
    no_ball_runs INT NOT NULL DEFAULT 0,
    bye_runs INT NOT NULL DEFAULT 0,
    leg_bye_runs INT NOT NULL DEFAULT 0,
    penalty_runs INT NOT NULL DEFAULT 0,
    is_legal BOOLEAN NOT NULL DEFAULT TRUE,
    is_boundary_four BOOLEAN NOT NULL DEFAULT FALSE,
    is_boundary_six BOOLEAN NOT NULL DEFAULT FALSE,
    wicket_type TEXT,
    dismissed_player_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    fielder_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    scorer_device_id TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

-- ============================================================================
-- INDEXES FOR PERFORMANCE & FK LOOKUPS
-- ============================================================================
CREATE INDEX IF NOT EXISTS idx_players_claimed_by_profile ON public.players(claimed_by_profile_id);
CREATE INDEX IF NOT EXISTS idx_players_created_by_profile ON public.players(created_by_profile_id);
CREATE INDEX IF NOT EXISTS idx_teams_owner_profile ON public.teams(owner_profile_id);
CREATE INDEX IF NOT EXISTS idx_team_players_team ON public.team_players(team_id);
CREATE INDEX IF NOT EXISTS idx_team_players_player ON public.team_players(player_id);
CREATE INDEX IF NOT EXISTS idx_matches_created_by_profile ON public.matches(created_by_profile_id);
CREATE INDEX IF NOT EXISTS idx_innings_match ON public.innings(match_id);
CREATE INDEX IF NOT EXISTS idx_match_players_match ON public.match_players(match_id);
CREATE INDEX IF NOT EXISTS idx_deliveries_match ON public.deliveries(match_id);

-- ============================================================================
-- ROW LEVEL SECURITY (RLS) POLICIES
-- ============================================================================
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.team_players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.matches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.innings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.match_players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.deliveries ENABLE ROW LEVEL SECURITY;

-- 1. Read access for authenticated users & anon
CREATE POLICY "Profiles readable by everyone" ON public.profiles FOR SELECT USING (deleted_at IS NULL);
CREATE POLICY "Players readable by everyone" ON public.players FOR SELECT USING (deleted_at IS NULL);
CREATE POLICY "Teams readable by everyone" ON public.teams FOR SELECT USING (deleted_at IS NULL);
CREATE POLICY "Team players readable by everyone" ON public.team_players FOR SELECT USING (deleted_at IS NULL);
CREATE POLICY "Matches readable by everyone" ON public.matches FOR SELECT USING (deleted_at IS NULL);
CREATE POLICY "Innings readable by everyone" ON public.innings FOR SELECT USING (deleted_at IS NULL);
CREATE POLICY "Match players readable by everyone" ON public.match_players FOR SELECT USING (deleted_at IS NULL);
CREATE POLICY "Deliveries readable by everyone" ON public.deliveries FOR SELECT USING (deleted_at IS NULL);

-- 2. Write policies for authenticated users
CREATE POLICY "Authenticated profile insert/update" ON public.profiles FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated player insert/update" ON public.players FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated team insert/update" ON public.teams FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated team_players insert/update" ON public.team_players FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated match insert/update" ON public.matches FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated innings insert/update" ON public.innings FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated match_players insert/update" ON public.match_players FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated delivery insert/update" ON public.deliveries FOR ALL USING (true) WITH CHECK (true);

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
    WHERE firebase_uid = p_firebase_uid AND deleted_at IS NULL;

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
    WHERE phone_normalized = p_phone_normalized AND deleted_at IS NULL;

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

-- Grant API access permissions safely (No unrestricted anonymous write)
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon;
GRANT ALL ON ALL TABLES IN SCHEMA public TO authenticated, service_role;
GRANT ALL ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated, service_role;
