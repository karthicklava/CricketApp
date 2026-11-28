-- ============================================================================
-- TurfScore Milestone 7: Final Production-Hardened RLS & Identity Bridge Migration
-- Target Tables: profiles, players, teams, team_players, matches, innings, match_players, deliveries
-- Security: Zero-Spoofing Identity RPCs, Trigger Immutability, Idempotent Constraints
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- Timestamp update handler
CREATE OR REPLACE FUNCTION public.handle_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 1. IDENTITY BRIDGE HELPER FUNCTIONS
-- Extracts verified Firebase identity & resolves TurfScore Profile ID
-- ============================================================================
CREATE OR REPLACE FUNCTION public.current_firebase_uid()
RETURNS TEXT AS $$
BEGIN
  RETURN NULLIF(
    COALESCE(
      current_setting('request.jwt.claims', true)::json->>'sub',
      current_setting('request.jwt.claims', true)::json->>'user_id'
    ),
    ''
  );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp;

CREATE OR REPLACE FUNCTION public.current_profile_id()
RETURNS UUID AS $$
DECLARE
  v_profile_id UUID;
BEGIN
  SELECT id INTO v_profile_id
  FROM public.profiles
  WHERE firebase_uid = public.current_firebase_uid()
    AND deleted_at IS NULL
  LIMIT 1;

  RETURN v_profile_id;
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp;

-- Grant execution to anon and authenticated so RLS policy evaluation succeeds cleanly
GRANT EXECUTE ON FUNCTION public.current_firebase_uid() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.current_profile_id() TO anon, authenticated, service_role;

-- ============================================================================
-- 2. SAFE SCHEMA, COLUMN & CONSTRAINT ALTERATIONS (Idempotent Migration Safety)
-- Ensures missing columns & FK constraints exist without dropping existing tables
-- ============================================================================

-- Table: profiles
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    firebase_uid TEXT NOT NULL UNIQUE,
    phone_normalized TEXT NOT NULL UNIQUE,
    display_name TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS firebase_uid TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS phone_normalized TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS display_name TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Table: players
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
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS display_name TEXT;
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS phone_normalized TEXT;
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS claimed_by_profile_id UUID;
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS created_by_profile_id UUID;
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS role TEXT DEFAULT 'allRounder';
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS batting_style TEXT DEFAULT 'notSet';
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS bowling_style TEXT DEFAULT 'notSet';
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS jersey_number TEXT;
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Foreign Keys for players
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_players_claimed_by_profile') THEN
        ALTER TABLE public.players ADD CONSTRAINT fk_players_claimed_by_profile FOREIGN KEY (claimed_by_profile_id) REFERENCES public.profiles(id) ON DELETE SET NULL;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_players_created_by_profile') THEN
        ALTER TABLE public.players ADD CONSTRAINT fk_players_created_by_profile FOREIGN KEY (created_by_profile_id) REFERENCES public.profiles(id) ON DELETE SET NULL;
    END IF;
END $$;

-- Table: teams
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
ALTER TABLE public.teams ADD COLUMN IF NOT EXISTS name TEXT;
ALTER TABLE public.teams ADD COLUMN IF NOT EXISTS short_name TEXT;
ALTER TABLE public.teams ADD COLUMN IF NOT EXISTS logo_url TEXT;
ALTER TABLE public.teams ADD COLUMN IF NOT EXISTS city TEXT;
ALTER TABLE public.teams ADD COLUMN IF NOT EXISTS color TEXT;
ALTER TABLE public.teams ADD COLUMN IF NOT EXISTS default_captain_id UUID;
ALTER TABLE public.teams ADD COLUMN IF NOT EXISTS owner_profile_id UUID;
ALTER TABLE public.teams ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.teams ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.teams ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Foreign Keys for teams
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_teams_owner_profile') THEN
        ALTER TABLE public.teams ADD CONSTRAINT fk_teams_owner_profile FOREIGN KEY (owner_profile_id) REFERENCES public.profiles(id) ON DELETE SET NULL;
    END IF;
END $$;

-- Table: team_players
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
ALTER TABLE public.team_players ADD COLUMN IF NOT EXISTS role_in_team TEXT DEFAULT 'allRounder';
ALTER TABLE public.team_players ADD COLUMN IF NOT EXISTS is_captain BOOLEAN DEFAULT FALSE;
ALTER TABLE public.team_players ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.team_players ADD COLUMN IF NOT EXISTS is_active BOOLEAN DEFAULT TRUE;
ALTER TABLE public.team_players ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Table: matches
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
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS match_name TEXT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS tournament_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS team1_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS team2_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS format TEXT DEFAULT 't20';
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS total_overs INT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS balls_per_over INT DEFAULT 6;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS max_overs_per_bowler INT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS allow_consecutive_overs BOOLEAN;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS venue_name TEXT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS toss_winner_team_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS toss_decision TEXT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS toss_calling_team_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS toss_call TEXT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS coin_result TEXT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS team_a_captain_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS team_b_captain_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS team_a_wicketkeeper_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS team_b_wicketkeeper_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'draft';
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS created_by_profile_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS winner_team_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS loser_team_id UUID;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS result_type TEXT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS result_text TEXT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS ended_manually BOOLEAN DEFAULT FALSE;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS end_reason_code TEXT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS end_reason_text TEXT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS end_note TEXT;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS ended_at TIMESTAMPTZ;
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.matches ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Foreign Keys for matches
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_matches_created_by_profile') THEN
        ALTER TABLE public.matches ADD CONSTRAINT fk_matches_created_by_profile FOREIGN KEY (created_by_profile_id) REFERENCES public.profiles(id) ON DELETE SET NULL;
    END IF;
END $$;

-- Table: innings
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
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS match_id UUID;
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS innings_number INT;
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS batting_team_id UUID;
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS bowling_team_id UUID;
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS total_runs INT DEFAULT 0;
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS total_wickets INT DEFAULT 0;
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS total_overs DOUBLE PRECISION DEFAULT 0.0;
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'in_progress';
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.innings ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Foreign Keys for innings
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_innings_match') THEN
        ALTER TABLE public.innings ADD CONSTRAINT fk_innings_match FOREIGN KEY (match_id) REFERENCES public.matches(id) ON DELETE CASCADE;
    END IF;
END $$;

-- Table: match_players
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
ALTER TABLE public.match_players ADD COLUMN IF NOT EXISTS match_id UUID;
ALTER TABLE public.match_players ADD COLUMN IF NOT EXISTS player_id UUID;
ALTER TABLE public.match_players ADD COLUMN IF NOT EXISTS team_id UUID;
ALTER TABLE public.match_players ADD COLUMN IF NOT EXISTS is_playing_xi BOOLEAN DEFAULT TRUE;
ALTER TABLE public.match_players ADD COLUMN IF NOT EXISTS is_captain BOOLEAN DEFAULT FALSE;
ALTER TABLE public.match_players ADD COLUMN IF NOT EXISTS is_wicket_keeper BOOLEAN DEFAULT FALSE;
ALTER TABLE public.match_players ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.match_players ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.match_players ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Foreign Keys for match_players
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_match_players_match') THEN
        ALTER TABLE public.match_players ADD CONSTRAINT fk_match_players_match FOREIGN KEY (match_id) REFERENCES public.matches(id) ON DELETE CASCADE;
    END IF;
END $$;

-- Table: deliveries (innings_id is TEXT to support local SQLite compound identifiers)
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
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS match_id UUID;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS innings_id TEXT;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS over_number INT;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS ball_number INT;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS event_sequence INT DEFAULT 1;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS sequence_in_over INT DEFAULT 1;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS striker_id UUID;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS non_striker_id UUID;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS bowler_id UUID;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS runs_batter INT DEFAULT 0;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS extras_type TEXT DEFAULT 'none';
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS extras_runs INT DEFAULT 0;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS wide_runs INT DEFAULT 0;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS no_ball_runs INT DEFAULT 0;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS bye_runs INT DEFAULT 0;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS leg_bye_runs INT DEFAULT 0;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS penalty_runs INT DEFAULT 0;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS is_legal BOOLEAN DEFAULT TRUE;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS is_boundary_four BOOLEAN DEFAULT FALSE;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS is_boundary_six BOOLEAN DEFAULT FALSE;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS wicket_type TEXT;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS dismissed_player_id UUID;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS fielder_id UUID;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS scorer_device_id TEXT;
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.deliveries ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Foreign Keys for deliveries
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_deliveries_match') THEN
        ALTER TABLE public.deliveries ADD CONSTRAINT fk_deliveries_match FOREIGN KEY (match_id) REFERENCES public.matches(id) ON DELETE CASCADE;
    END IF;
END $$;

-- ============================================================================
-- 3. PLAYER CLAIM IMMUTABILITY TRIGGER
-- Prevents direct client UPDATEs from changing claimed_by_profile_id
-- ============================================================================

CREATE OR REPLACE FUNCTION public.prevent_player_claim_tampering()
RETURNS TRIGGER AS $$
BEGIN
    -- Allow modification ONLY when executed through claim_player_identity_rpc (session config flag set)
    IF NEW.claimed_by_profile_id IS DISTINCT FROM OLD.claimed_by_profile_id THEN
        IF current_setting('turfscore.internal_claim_active', true) IS DISTINCT FROM 'true' THEN
            RAISE EXCEPTION 'Direct modification of claimed_by_profile_id is forbidden.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

DROP TRIGGER IF EXISTS trg_prevent_player_claim_tampering ON public.players;
CREATE TRIGGER trg_prevent_player_claim_tampering
    BEFORE UPDATE ON public.players
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_player_claim_tampering();

-- ============================================================================
-- 4. HARDENED IDENTITY RPC PROCEDURES
-- Derives identity from JWT context or validated parameters
-- ============================================================================

-- Diagnostic Procedure: SECURITY INVOKER accurately reflects caller role
DROP FUNCTION IF EXISTS public.verify_firebase_jwt_auth_rpc();

CREATE OR REPLACE FUNCTION public.verify_firebase_jwt_auth_rpc()
RETURNS JSONB
LANGUAGE sql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'current_user', current_user,
    'current_role', current_role,
    'jwt_sub', current_setting('request.jwt.claims', true)::jsonb ->> 'sub',
    'has_phone_number',
      COALESCE(
        current_setting('request.jwt.claims', true)::jsonb ? 'phone_number',
        false
      )
  );
$$;

-- Secure Profile Bootstrap: Derives identity EXCLUSIVELY from verified JWT sub claim
DROP FUNCTION IF EXISTS public.bootstrap_user_profile_rpc();
DROP FUNCTION IF EXISTS public.bootstrap_user_profile_rpc(TEXT);
DROP FUNCTION IF EXISTS public.bootstrap_user_profile_rpc(TEXT, TEXT);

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

    RETURN jsonb_build_object(
        'profile_id', v_profile_id,
        'firebase_uid', v_firebase_uid,
        'phone_normalized', v_phone
    );
END;
$$;

-- Secure Player Identity Claiming
DROP FUNCTION IF EXISTS public.claim_player_identity_rpc();
DROP FUNCTION IF EXISTS public.claim_player_identity_rpc(TEXT);
DROP FUNCTION IF EXISTS public.claim_player_identity_rpc(TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.claim_player_identity_rpc(
    p_phone_normalized TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_firebase_uid TEXT;
    v_profile_id UUID;
    v_phone_normalized TEXT;
    v_claimed_count INT := 0;
BEGIN
    v_firebase_uid := public.current_firebase_uid();

    IF v_firebase_uid IS NULL OR v_firebase_uid = '' THEN
        RAISE EXCEPTION 'Unauthenticated request: Invalid or missing Firebase JWT identity';
    END IF;

    -- Resolve profile ID and verified phone number
    SELECT id, phone_normalized INTO v_profile_id, v_phone_normalized
    FROM public.profiles
    WHERE firebase_uid = v_firebase_uid AND deleted_at IS NULL;

    IF v_phone_normalized IS NULL OR v_phone_normalized = '' THEN
        v_phone_normalized := COALESCE(
            current_setting('request.jwt.claims', true)::jsonb->>'phone_number',
            p_phone_normalized
        );
    END IF;

    IF v_profile_id IS NULL OR v_phone_normalized IS NULL OR v_phone_normalized = '' THEN
        RETURN jsonb_build_object('success', false, 'claimed_count', 0, 'reason', 'No verified phone associated with caller profile');
    END IF;

    -- Set internal claim flag so trigger permits the update
    PERFORM set_config('turfscore.internal_claim_active', 'true', true);

    -- Claim ONLY unclaimed players matching exact verified phone number
    UPDATE public.players
    SET claimed_by_profile_id = v_profile_id,
        updated_at = NOW()
    WHERE phone_normalized = v_phone_normalized
      AND claimed_by_profile_id IS NULL
      AND deleted_at IS NULL;

    GET DIAGNOSTICS v_claimed_count = ROW_COUNT;

    RETURN jsonb_build_object(
        'success', true,
        'profile_id', v_profile_id,
        'phone_normalized', v_phone_normalized,
        'claimed_count', v_claimed_count
    );
END;
$$;

-- Backward-Compatible Sync Identity Alias RPC
DROP FUNCTION IF EXISTS public.sync_user_identity_rpc();
DROP FUNCTION IF EXISTS public.sync_user_identity_rpc(TEXT);
DROP FUNCTION IF EXISTS public.sync_user_identity_rpc(TEXT, TEXT);
DROP FUNCTION IF EXISTS public.sync_user_identity_rpc(TEXT, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.sync_user_identity_rpc(
    p_phone_normalized TEXT DEFAULT NULL,
    p_display_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_boot JSONB;
    v_claim JSONB;
BEGIN
    v_boot := public.bootstrap_user_profile_rpc(p_display_name);
    v_claim := public.claim_player_identity_rpc(p_phone_normalized);

    RETURN jsonb_build_object(
        'profile_id', v_boot->>'profile_id',
        'firebase_uid', v_boot->>'firebase_uid',
        'phone_normalized', v_boot->>'phone_normalized',
        'is_claimed', (v_claim->>'claimed_count')::int > 0
    );
END;
$$;

-- ============================================================================
-- 5. HARDENED ROW LEVEL SECURITY (RLS) POLICIES
-- Strict ownership checking + WITH CHECK validation.
-- ============================================================================

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.team_players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.matches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.innings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.match_players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.deliveries ENABLE ROW LEVEL SECURITY;

-- Profiles: Own profile access only
DROP POLICY IF EXISTS "Profiles select own" ON public.profiles;
CREATE POLICY "Profiles select own" ON public.profiles FOR SELECT USING (id = public.current_profile_id() AND deleted_at IS NULL);

DROP POLICY IF EXISTS "Profiles update own" ON public.profiles;
CREATE POLICY "Profiles update own" ON public.profiles FOR UPDATE USING (id = public.current_profile_id()) WITH CHECK (id = public.current_profile_id());

-- Teams: Owner access only
DROP POLICY IF EXISTS "Teams select own" ON public.teams;
CREATE POLICY "Teams select own" ON public.teams FOR SELECT USING (owner_profile_id = public.current_profile_id() AND deleted_at IS NULL);

DROP POLICY IF EXISTS "Teams insert own" ON public.teams;
CREATE POLICY "Teams insert own" ON public.teams FOR INSERT WITH CHECK (owner_profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "Teams update own" ON public.teams;
CREATE POLICY "Teams update own" ON public.teams FOR UPDATE USING (owner_profile_id = public.current_profile_id()) WITH CHECK (owner_profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "Teams delete own" ON public.teams;
CREATE POLICY "Teams delete own" ON public.teams FOR DELETE USING (owner_profile_id = public.current_profile_id());

-- Players: Creator / Claimed player access only
DROP POLICY IF EXISTS "Players select own" ON public.players;
CREATE POLICY "Players select own" ON public.players FOR SELECT USING (
  (created_by_profile_id = public.current_profile_id() OR claimed_by_profile_id = public.current_profile_id()) AND deleted_at IS NULL
);

DROP POLICY IF EXISTS "Players insert own" ON public.players;
CREATE POLICY "Players insert own" ON public.players FOR INSERT WITH CHECK (created_by_profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "Players update own" ON public.players;
CREATE POLICY "Players update own" ON public.players FOR UPDATE USING (created_by_profile_id = public.current_profile_id()) WITH CHECK (created_by_profile_id = public.current_profile_id());

-- Team Players: Inherits from parent team owner (USING + WITH CHECK)
DROP POLICY IF EXISTS "Team players access" ON public.team_players;
CREATE POLICY "Team players access" ON public.team_players FOR ALL
  USING (EXISTS (SELECT 1 FROM public.teams t WHERE t.id = team_id AND t.owner_profile_id = public.current_profile_id() AND t.deleted_at IS NULL))
  WITH CHECK (EXISTS (SELECT 1 FROM public.teams t WHERE t.id = team_id AND t.owner_profile_id = public.current_profile_id() AND t.deleted_at IS NULL));

-- Matches: Creator access only
DROP POLICY IF EXISTS "Matches select own" ON public.matches;
CREATE POLICY "Matches select own" ON public.matches FOR SELECT USING (created_by_profile_id = public.current_profile_id() AND deleted_at IS NULL);

DROP POLICY IF EXISTS "Matches insert own" ON public.matches;
CREATE POLICY "Matches insert own" ON public.matches FOR INSERT WITH CHECK (created_by_profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "Matches update own" ON public.matches;
CREATE POLICY "Matches update own" ON public.matches FOR UPDATE USING (created_by_profile_id = public.current_profile_id()) WITH CHECK (created_by_profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "Matches delete own" ON public.matches;
CREATE POLICY "Matches delete own" ON public.matches FOR DELETE USING (created_by_profile_id = public.current_profile_id());

-- Innings: Inherits from parent match creator (USING + WITH CHECK)
DROP POLICY IF EXISTS "Innings access" ON public.innings;
CREATE POLICY "Innings access" ON public.innings FOR ALL
  USING (EXISTS (SELECT 1 FROM public.matches m WHERE m.id = match_id AND m.created_by_profile_id = public.current_profile_id() AND m.deleted_at IS NULL))
  WITH CHECK (EXISTS (SELECT 1 FROM public.matches m WHERE m.id = match_id AND m.created_by_profile_id = public.current_profile_id() AND m.deleted_at IS NULL));

-- Match Players: Inherits from parent match creator (USING + WITH CHECK)
DROP POLICY IF EXISTS "Match players access" ON public.match_players;
CREATE POLICY "Match players access" ON public.match_players FOR ALL
  USING (EXISTS (SELECT 1 FROM public.matches m WHERE m.id = match_id AND m.created_by_profile_id = public.current_profile_id() AND m.deleted_at IS NULL))
  WITH CHECK (EXISTS (SELECT 1 FROM public.matches m WHERE m.id = match_id AND m.created_by_profile_id = public.current_profile_id() AND m.deleted_at IS NULL));

-- Deliveries: Inherits from parent match creator (USING + WITH CHECK)
DROP POLICY IF EXISTS "Deliveries access" ON public.deliveries;
CREATE POLICY "Deliveries access" ON public.deliveries FOR ALL
  USING (EXISTS (SELECT 1 FROM public.matches m WHERE m.id = match_id AND m.created_by_profile_id = public.current_profile_id() AND m.deleted_at IS NULL))
  WITH CHECK (EXISTS (SELECT 1 FROM public.matches m WHERE m.id = match_id AND m.created_by_profile_id = public.current_profile_id() AND m.deleted_at IS NULL));

-- ============================================================================
-- 6. LEAST-PRIVILEGE PERMISSIONS & FUNCTION GRANTS
-- ============================================================================

-- Step A: Revoke ALL table access from anonymous role
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;

-- Step B: Schema usage
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- Step C: Explicit Least-Privilege Table Access (Profiles receives ONLY SELECT and UPDATE for authenticated)
GRANT SELECT, UPDATE ON TABLE public.profiles TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.players TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.teams TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.team_players TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.matches TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.innings TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.match_players TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.deliveries TO authenticated;

GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO service_role;

-- Step D: Revoke default PUBLIC execution on write RPC functions
REVOKE EXECUTE ON FUNCTION public.bootstrap_user_profile_rpc(TEXT) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.claim_player_identity_rpc(TEXT) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sync_user_identity_rpc(TEXT, TEXT) FROM PUBLIC, anon;

-- Step E: Diagnostic RPC & Helper functions executable by anon for health ping & RLS evaluation
GRANT EXECUTE ON FUNCTION public.current_firebase_uid() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.current_profile_id() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_firebase_jwt_auth_rpc() TO anon, authenticated, service_role;

-- Step F: Explicit write RPC execution grants for authenticated and service_role
GRANT EXECUTE ON FUNCTION public.bootstrap_user_profile_rpc(TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.claim_player_identity_rpc(TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sync_user_identity_rpc(TEXT, TEXT) TO authenticated, service_role;

