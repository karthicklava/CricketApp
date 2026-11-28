-- ============================================================================
-- TurfScore Milestone 3: Cloud Data Foundation Migration
-- Tables: profiles, players, teams, team_players
-- Includes: Indexes, Triggers, and Row Level Security (RLS) Policies
-- ============================================================================

-- Enable pgcrypto for UUID generation if not already enabled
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
-- Maps primary key to Supabase Auth / User ID
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    display_name TEXT NOT NULL,
    avatar_url TEXT,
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
-- Independent player records (can be created before a player registers)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.players (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    display_name TEXT NOT NULL,
    phone_normalized TEXT,
    owner_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_by_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    role TEXT NOT NULL DEFAULT 'allRounder',
    batting_style TEXT NOT NULL DEFAULT 'notSet',
    bowling_style TEXT NOT NULL DEFAULT 'notSet',
    jersey_number TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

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
    created_by_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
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
    is_captain BOOLEAN NOT NULL DEFAULT FALSE,
    role TEXT NOT NULL DEFAULT 'allRounder',
    joined_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    PRIMARY KEY (team_id, player_id)
);

-- ============================================================================
-- INDEXES FOR PERFORMANCE & LOOKUPS
-- ============================================================================
CREATE INDEX IF NOT EXISTS idx_players_owner_user_id ON public.players(owner_user_id);
CREATE INDEX IF NOT EXISTS idx_players_created_by_user_id ON public.players(created_by_user_id);
CREATE INDEX IF NOT EXISTS idx_players_phone_normalized ON public.players(phone_normalized);
CREATE INDEX IF NOT EXISTS idx_teams_created_by_user_id ON public.teams(created_by_user_id);
CREATE INDEX IF NOT EXISTS idx_team_players_team_id ON public.team_players(team_id);
CREATE INDEX IF NOT EXISTS idx_team_players_player_id ON public.team_players(player_id);

-- ============================================================================
-- ROW LEVEL SECURITY (RLS)
-- ============================================================================

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.team_players ENABLE ROW LEVEL SECURITY;

-- ----------------------------------------------------------------------------
-- RLS POLICIES: profiles
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "Public profiles are viewable by authenticated users" ON public.profiles;
CREATE POLICY "Public profiles are viewable by authenticated users"
    ON public.profiles FOR SELECT
    USING (true);

DROP POLICY IF EXISTS "Users can insert their own profile" ON public.profiles;
CREATE POLICY "Users can insert their own profile"
    ON public.profiles FOR INSERT
    WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "Users can update their own profile" ON public.profiles;
CREATE POLICY "Users can update their own profile"
    ON public.profiles FOR UPDATE
    USING (auth.uid() = id);

-- ----------------------------------------------------------------------------
-- RLS POLICIES: players
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "Players are viewable by authenticated users" ON public.players;
CREATE POLICY "Players are viewable by authenticated users"
    ON public.players FOR SELECT
    USING (true);

DROP POLICY IF EXISTS "Authenticated users can create players" ON public.players;
CREATE POLICY "Authenticated users can create players"
    ON public.players FOR INSERT
    WITH CHECK (
        auth.role() = 'authenticated' AND (
            created_by_user_id IS NULL OR created_by_user_id = auth.uid()
        )
    );

DROP POLICY IF EXISTS "Creators or owners can update players" ON public.players;
CREATE POLICY "Creators or owners can update players"
    ON public.players FOR UPDATE
    USING (
        created_by_user_id = auth.uid() OR
        owner_user_id = auth.uid() OR
        owner_user_id IS NULL
    );

-- ----------------------------------------------------------------------------
-- RLS POLICIES: teams
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "Teams are viewable by everyone" ON public.teams;
CREATE POLICY "Teams are viewable by everyone"
    ON public.teams FOR SELECT
    USING (true);

DROP POLICY IF EXISTS "Authenticated users can create teams" ON public.teams;
CREATE POLICY "Authenticated users can create teams"
    ON public.teams FOR INSERT
    WITH CHECK (
        auth.role() = 'authenticated' AND (
            created_by_user_id IS NULL OR created_by_user_id = auth.uid()
        )
    );

DROP POLICY IF EXISTS "Team creators or captains can update teams" ON public.teams;
CREATE POLICY "Team creators or captains can update teams"
    ON public.teams FOR UPDATE
    USING (
        created_by_user_id = auth.uid() OR
        EXISTS (
            SELECT 1 FROM public.team_players tp
            JOIN public.players p ON p.id = tp.player_id
            WHERE tp.team_id = public.teams.id
              AND p.owner_user_id = auth.uid()
              AND tp.is_captain = true
        )
    );

-- ----------------------------------------------------------------------------
-- RLS POLICIES: team_players
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "Team members are viewable by everyone" ON public.team_players;
CREATE POLICY "Team members are viewable by everyone"
    ON public.team_players FOR SELECT
    USING (true);

DROP POLICY IF EXISTS "Team creators or captains can manage team players" ON public.team_players;
CREATE POLICY "Team creators or captains can manage team players"
    ON public.team_players FOR ALL
    USING (
        EXISTS (
            SELECT 1 FROM public.teams t
            WHERE t.id = team_id AND (
                t.created_by_user_id = auth.uid() OR
                EXISTS (
                    SELECT 1 FROM public.team_players tp
                    JOIN public.players p ON p.id = tp.player_id
                    WHERE tp.team_id = t.id
                      AND p.owner_user_id = auth.uid()
                      AND tp.is_captain = true
                )
            )
        )
    );
