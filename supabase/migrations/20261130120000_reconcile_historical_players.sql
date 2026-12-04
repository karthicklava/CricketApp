BEGIN;

-- Existing duplicates must be reviewed before adding the unique index.
CREATE UNIQUE INDEX IF NOT EXISTS idx_players_one_canonical_per_profile
  ON public.players (claimed_by_profile_id)
  WHERE claimed_by_profile_id IS NOT NULL AND deleted_at IS NULL;

-- Existing player insert policy scopes the scorer, so enforce canonical
-- assignment at the row as well. Trusted profile RPCs run as their definer.
CREATE OR REPLACE FUNCTION public.protect_registered_player_on_write()
RETURNS trigger
LANGUAGE plpgsql SET search_path = ''
AS $$
BEGIN
  IF current_user = 'authenticated' THEN
    IF TG_OP = 'INSERT' THEN
      IF NEW.claimed_by_profile_id IS NOT NULL THEN
        RAISE EXCEPTION 'Registered player assignment requires profile setup'
          USING ERRCODE = '42501';
      END IF;
    ELSIF NEW.claimed_by_profile_id IS DISTINCT FROM OLD.claimed_by_profile_id
       OR (OLD.claimed_by_profile_id IS NOT NULL AND
         OLD.claimed_by_profile_id IS DISTINCT FROM public.current_profile_id()) THEN
      RAISE EXCEPTION 'Only the registered account can edit its playing details'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS protect_registered_player_on_write ON public.players;
CREATE TRIGGER protect_registered_player_on_write
BEFORE INSERT OR UPDATE ON public.players
FOR EACH ROW EXECUTE FUNCTION public.protect_registered_player_on_write();

-- Historical rows keep their own UUIDs. Only the server writes this mapping.
CREATE TABLE IF NOT EXISTS public.historical_player_links (
  historical_player_id uuid PRIMARY KEY REFERENCES public.players(id),
  canonical_player_id uuid NOT NULL REFERENCES public.players(id),
  verified_phone text NOT NULL,
  CHECK (historical_player_id <> canonical_player_id)
);
ALTER TABLE public.historical_player_links ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.historical_player_links FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.historical_player_name_key(p_name text)
RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = ''
AS $$
  SELECT trim(regexp_replace(lower(p_name), '[[:space:][:punct:]]+', ' ', 'g'));
$$;

CREATE OR REPLACE FUNCTION public.historical_player_name_matches(
  p_alias text, p_registered text
)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = ''
AS $$
  WITH names AS (
    SELECT string_to_array(public.historical_player_name_key(p_alias), ' ') AS alias,
           string_to_array(public.historical_player_name_key(p_registered), ' ') AS registered
  )
  SELECT alias = registered OR (
    cardinality(alias) BETWEEN 1 AND cardinality(registered)
    AND NOT EXISTS (
      SELECT FROM unnest(alias) WITH ORDINALITY AS a(word, pos)
      WHERE a.word <> registered[a.pos::int]
        AND NOT (length(a.word) = 1 AND a.word = left(registered[a.pos::int], 1))
    )
    AND EXISTS (
      SELECT FROM unnest(alias) WITH ORDINALITY AS a(word, pos)
      WHERE length(a.word) > 1 AND a.word = registered[a.pos::int]
    )
  ) FROM names
  WHERE public.historical_player_name_key(p_alias) NOT IN
    ('', 'player', 'guest scorer', 'guest user', 'turfscore player');
$$;

-- Some deployed projects still bootstrap only the profile. Establish the
-- canonical row under the same UID lock as onboarding and preserve its fields.
CREATE OR REPLACE FUNCTION public.bootstrap_user_profile_rpc(p_display_name text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_uid text := public.current_firebase_uid();
  v_phone text := nullif(current_setting('request.jwt.claims', true), '')::jsonb
    ->> 'phone_number';
  v_profile uuid;
  v_canonical uuid;
  v_name text;
  v_requested text := nullif(trim(p_display_name), '');
BEGIN
  IF nullif(v_uid, '') IS NULL OR v_phone IS NULL
     OR v_phone !~ '^[+][1-9][0-9]{7,14}$' THEN
    RAISE EXCEPTION 'Verified phone required' USING ERRCODE = '42501';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_uid, 0));
  IF public.historical_player_name_key(v_requested) IN
      ('', 'player', 'guest scorer', 'guest user', 'turfscore player') THEN
    v_requested := NULL;
  END IF;

  SELECT id, display_name INTO v_profile, v_name FROM public.profiles
  WHERE firebase_uid = v_uid AND deleted_at IS NULL;
  IF public.historical_player_name_key(v_name) IN
      ('', 'player', 'guest scorer', 'guest user', 'turfscore player') THEN
    v_name := NULL;
  END IF;
  v_name := coalesce(v_name, v_requested);
  IF v_profile IS NULL THEN
    INSERT INTO public.profiles(firebase_uid, phone_normalized, display_name)
    VALUES (v_uid, v_phone, v_name) RETURNING id INTO v_profile;
  ELSE
    UPDATE public.profiles SET phone_normalized = v_phone,
      display_name = v_name, updated_at = now() WHERE id = v_profile;
  END IF;

  SELECT id INTO v_canonical FROM public.players
  WHERE claimed_by_profile_id = v_profile AND deleted_at IS NULL;
  IF v_canonical IS NULL AND v_name IS NOT NULL THEN
    INSERT INTO public.players(display_name, phone_normalized, created_by_profile_id,
      claimed_by_profile_id, role, batting_style, bowling_style)
    VALUES (v_name, v_phone, v_profile, v_profile, 'allRounder', 'notSet', 'notSet')
    RETURNING id INTO v_canonical;
  ELSIF v_canonical IS NOT NULL THEN
    UPDATE public.players SET phone_normalized = v_phone,
      display_name = CASE
        WHEN v_name IS NOT NULL AND public.historical_player_name_key(display_name) IN
          ('', 'player', 'guest scorer', 'guest user', 'turfscore player')
        THEN v_name ELSE display_name END,
      updated_at = now()
    WHERE id = v_canonical;
  END IF;

  RETURN jsonb_build_object('profile_id', v_profile, 'firebase_uid', v_uid,
    'display_name', v_name, 'phone_normalized', v_phone, 'player_id', v_canonical);
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_player_identity_rpc(p_phone_normalized text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_profile uuid := public.current_profile_id();
  v_phone text := nullif(current_setting('request.jwt.claims', true), '')::jsonb
    ->> 'phone_number';
  v_canonical uuid;
  v_name text;
  v_count integer;
BEGIN
  SELECT p.id, pr.display_name INTO v_canonical, v_name
  FROM public.profiles pr LEFT JOIN public.players p
    ON p.claimed_by_profile_id = pr.id AND p.deleted_at IS NULL
  WHERE pr.id = v_profile AND pr.phone_normalized = v_phone
    AND v_phone ~ '^[+][1-9][0-9]{7,14}$';
  IF v_canonical IS NULL AND public.historical_player_name_key(v_name) NOT IN
      ('', 'player', 'guest scorer', 'guest user', 'turfscore player') THEN
    v_canonical := (public.bootstrap_user_profile_rpc(NULL)->>'player_id')::uuid;
  END IF;

  IF v_canonical IS NULL THEN
    RETURN jsonb_build_object('success', false, 'claimed_count', 0,
      'historical_player_ids', '[]'::jsonb);
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_phone, 4));

  WITH candidates AS MATERIALIZED (
    SELECT p.id, p.display_name
    FROM public.players p
    WHERE p.phone_normalized = v_phone AND p.claimed_by_profile_id IS NULL
      AND p.deleted_at IS NULL AND EXISTS (
        SELECT FROM public.match_players mp JOIN public.matches m ON m.id = mp.match_id
        WHERE mp.player_id = p.id AND mp.is_playing_xi AND mp.deleted_at IS NULL
          AND m.status = 'completed' AND m.deleted_at IS NULL
          AND mp.team_id IN (m.team1_id, m.team2_id)
      )
  ), inserted AS (
    INSERT INTO public.historical_player_links(historical_player_id, canonical_player_id, verified_phone)
    SELECT c.id, v_canonical, v_phone FROM candidates c
    WHERE public.historical_player_name_matches(c.display_name, v_name)
    ON CONFLICT (historical_player_id) DO NOTHING
    RETURNING historical_player_id
  )
  SELECT count(*) INTO v_count FROM inserted;

  RETURN jsonb_build_object(
    'success', true, 'profile_id', v_profile, 'canonical_player_id', v_canonical,
    'claimed_count', v_count,
    'historical_player_ids', coalesce((
      SELECT jsonb_agg(l.historical_player_id ORDER BY l.historical_player_id)
      FROM public.historical_player_links l
      JOIN public.players p ON p.id = l.historical_player_id
      WHERE l.canonical_player_id = v_canonical AND l.verified_phone = v_phone
        AND p.deleted_at IS NULL AND p.claimed_by_profile_id IS NULL
        AND p.phone_normalized = v_phone
        AND public.historical_player_name_matches(p.display_name, v_name)
    ), '[]'::jsonb),
    'unresolved_count', (
      SELECT count(*) FROM public.players p
      WHERE p.phone_normalized = v_phone AND p.id <> v_canonical
        AND p.deleted_at IS NULL
        AND EXISTS (
          SELECT FROM public.match_players mp JOIN public.matches m ON m.id = mp.match_id
          WHERE mp.player_id = p.id AND mp.is_playing_xi AND mp.deleted_at IS NULL
            AND m.status = 'completed' AND m.deleted_at IS NULL
            AND mp.team_id IN (m.team1_id, m.team2_id)
        )
        AND NOT EXISTS (
          SELECT FROM public.historical_player_links l
          WHERE l.historical_player_id = p.id AND l.canonical_player_id = v_canonical
            AND l.verified_phone = v_phone AND p.claimed_by_profile_id IS NULL
            AND public.historical_player_name_matches(p.display_name, v_name)
        )
    )
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.can_read_participant_scorecard(p_match_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  WITH caller AS (
    SELECT pr.id, pr.display_name, pr.phone_normalized AS phone,
      nullif(current_setting('request.jwt.claims', true), '')::jsonb
        ->> 'phone_number' AS verified_phone
    FROM public.profiles pr WHERE pr.id = public.current_profile_id()
  )
  SELECT EXISTS (
    SELECT FROM public.matches m
    JOIN public.match_players mp ON mp.match_id = m.id
    JOIN public.players p ON p.id = mp.player_id
    CROSS JOIN caller c
    WHERE m.id = p_match_id AND m.status = 'completed' AND m.deleted_at IS NULL
      AND mp.is_playing_xi AND mp.deleted_at IS NULL AND mp.team_id IN (m.team1_id, m.team2_id)
      AND (
        (p.claimed_by_profile_id = c.id AND (nullif(p.phone_normalized, '') IS NULL
          OR p.phone_normalized = c.verified_phone))
        OR (p.claimed_by_profile_id IS NULL AND p.deleted_at IS NULL
          AND c.phone = c.verified_phone AND p.phone_normalized = c.verified_phone
          AND public.historical_player_name_matches(p.display_name, c.display_name)
          AND EXISTS (
            SELECT FROM public.historical_player_links l
            JOIN public.players canonical ON canonical.id = l.canonical_player_id
            WHERE l.historical_player_id = p.id AND l.verified_phone = c.verified_phone
              AND canonical.claimed_by_profile_id = c.id AND canonical.deleted_at IS NULL
          ))
      )
  );
$$;

-- The directory returns display data for authorized scorecards and no phone data.
CREATE OR REPLACE FUNCTION public.get_participant_scorecard_directory_rpc(p_match_ids uuid[])
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  WITH shared AS MATERIALIZED (
    SELECT m.id, m.team1_id, m.team2_id
    FROM public.matches m
    WHERE m.id = ANY(p_match_ids)
      AND m.created_by_profile_id IS DISTINCT FROM public.current_profile_id()
      AND public.can_read_participant_scorecard(m.id)
  )
  SELECT jsonb_build_object(
    'teams', coalesce((
      SELECT jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'short_name', t.short_name))
      FROM public.teams t WHERE t.id IN (SELECT team1_id FROM shared UNION SELECT team2_id FROM shared)
    ), '[]'::jsonb),
    'players', coalesce((
      SELECT jsonb_agg(jsonb_build_object('id', p.id, 'display_name', p.display_name))
      FROM public.players p WHERE p.id IN (
        SELECT mp.player_id FROM public.match_players mp JOIN shared m ON m.id = mp.match_id
        WHERE mp.is_playing_xi AND mp.deleted_at IS NULL AND mp.team_id IN (m.team1_id, m.team2_id)
      )
    ), '[]'::jsonb)
  );
$$;

CREATE OR REPLACE FUNCTION public.reconcile_my_historical_players_rpc()
RETURNS jsonb
LANGUAGE sql SET search_path = ''
AS $$
  SELECT public.claim_player_identity_rpc();
$$;

-- Serialize the two app entry points before canonical selection/creation.
CREATE OR REPLACE FUNCTION public.sync_user_identity_rpc(
  p_phone_normalized text DEFAULT NULL, p_display_name text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_boot jsonb;
  v_claim jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(public.current_firebase_uid(), 0));
  v_boot := public.bootstrap_user_profile_rpc(p_display_name);
  v_claim := public.claim_player_identity_rpc();
  RETURN jsonb_build_object(
    'profile_id', v_boot->>'profile_id',
    'firebase_uid', v_boot->>'firebase_uid',
    'phone_normalized', v_boot->>'phone_normalized',
    'is_claimed', coalesce((v_claim->>'claimed_count')::int, 0) > 0
  );
END;
$$;

REVOKE ALL ON FUNCTION public.reconcile_my_historical_players_rpc() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reconcile_my_historical_players_rpc() TO authenticated;
REVOKE ALL ON FUNCTION public.claim_player_identity_rpc(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_player_identity_rpc(text) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
