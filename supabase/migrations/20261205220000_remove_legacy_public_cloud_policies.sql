-- Depends on the milestone 7 ownership policies and Firebase profile mapping.
-- Remove the legacy permissive policies, which otherwise combine with owner
-- policies using OR. Participant scorecard SELECT policies are separate.
BEGIN;

DROP POLICY IF EXISTS "Authenticated profile insert/update" ON public.profiles;
DROP POLICY IF EXISTS "Profiles readable by everyone" ON public.profiles;
DROP POLICY IF EXISTS "Authenticated player insert/update" ON public.players;
DROP POLICY IF EXISTS "Players readable by everyone" ON public.players;
DROP POLICY IF EXISTS "Authenticated team insert/update" ON public.teams;
DROP POLICY IF EXISTS "Teams readable by everyone" ON public.teams;
DROP POLICY IF EXISTS "Authenticated team_players insert/update" ON public.team_players;
DROP POLICY IF EXISTS "Team players readable by everyone" ON public.team_players;
DROP POLICY IF EXISTS "Authenticated match insert/update" ON public.matches;
DROP POLICY IF EXISTS "Matches readable by everyone" ON public.matches;
DROP POLICY IF EXISTS "Authenticated innings insert/update" ON public.innings;
DROP POLICY IF EXISTS "Innings readable by everyone" ON public.innings;
DROP POLICY IF EXISTS "Authenticated match_players insert/update" ON public.match_players;
DROP POLICY IF EXISTS "Match players readable by everyone" ON public.match_players;
DROP POLICY IF EXISTS "Authenticated delivery insert/update" ON public.deliveries;
DROP POLICY IF EXISTS "Deliveries readable by everyone" ON public.deliveries;

-- Keep the existing predicates and restrict their direct table access to
-- the authenticated role. Missing owner policies abort the transaction.
ALTER POLICY "Profiles select own" ON public.profiles TO authenticated;
ALTER POLICY "Profiles update own" ON public.profiles TO authenticated;
ALTER POLICY "Players select own" ON public.players TO authenticated;
ALTER POLICY "Players insert own" ON public.players TO authenticated;
ALTER POLICY "Players update own" ON public.players TO authenticated;
ALTER POLICY "Teams select own" ON public.teams TO authenticated;
ALTER POLICY "Teams insert own" ON public.teams TO authenticated;
ALTER POLICY "Teams update own" ON public.teams TO authenticated;
ALTER POLICY "Teams delete own" ON public.teams TO authenticated;
ALTER POLICY "Team players access" ON public.team_players TO authenticated;
ALTER POLICY "Matches select own" ON public.matches TO authenticated;
ALTER POLICY "Matches insert own" ON public.matches TO authenticated;
ALTER POLICY "Matches update own" ON public.matches TO authenticated;
ALTER POLICY "Matches delete own" ON public.matches TO authenticated;
ALTER POLICY "Innings access" ON public.innings TO authenticated;
ALTER POLICY "Match players access" ON public.match_players TO authenticated;
ALTER POLICY "Deliveries access" ON public.deliveries TO authenticated;

REVOKE ALL PRIVILEGES ON TABLE
  public.profiles, public.players, public.teams, public.team_players,
  public.matches, public.innings, public.match_players, public.deliveries
FROM PUBLIC, anon;

COMMIT;
