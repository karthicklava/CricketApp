-- TurfScore Google Play Reviewer Sample Data Seed (Idempotent)
-- Purpose:
--   Populate reusable sample teams, players, a completed 1-over match (with batting
--   and bowling stats for My Statistics), a draft match, and notifications for the
--   dedicated Google Play +91 reviewer account.
--
-- Prerequisites:
--   1. Configure a fictional +91 test phone number + static 6-digit OTP in
--      Firebase Console -> Authentication -> Sign-in method -> Phone -> Phone numbers for testing.
--   2. Sign in once in the app using that +91 test phone number and complete Profile Setup.
--   3. Confirm the Firebase user's custom role claim is assigned by the deployed
--      trusted role-claim flow and the app has refreshed its Firebase ID token.
--   4. Update v_reviewer_phone below to match your exact +91 E.164 test phone number
--      and run this script in Supabase Dashboard -> SQL Editor.
--
-- Safe to re-run:
--   Uses deterministic UUIDs so re-running resets the sample records cleanly.

BEGIN;

DO $$
DECLARE
    -- Set only to the dedicated fictional Firebase reviewer number after review.
    -- Empty by default so this fixture fails closed until deliberately configured.
    v_reviewer_phone TEXT := '';

    v_profile_id UUID;
    v_reviewer_player_id UUID;

    -- Deterministic sample player IDs (non-reviewer teammates & opponents)
    v_p_teammate_1 UUID := '11111111-aaaa-4111-8111-000000000002';
    v_p_teammate_2 UUID := '11111111-aaaa-4111-8111-000000000003';
    v_p_opp_1      UUID := '11111111-aaaa-4111-8111-000000000004';
    v_p_opp_2      UUID := '11111111-aaaa-4111-8111-000000000005';
    v_p_opp_3      UUID := '11111111-aaaa-4111-8111-000000000006';

    -- Deterministic sample team IDs
    v_team_hawks    UUID := '22222222-bbbb-4222-8222-000000000001';
    v_team_strikers UUID := '22222222-bbbb-4222-8222-000000000002';

    -- Deterministic sample match & innings IDs
    v_completed_match_id UUID := '33333333-cccc-4333-8333-000000000001';
    v_draft_match_id     UUID := '33333333-cccc-4333-8333-000000000002';
    v_inn1_id            UUID := '44444444-dddd-4444-8444-000000000001';
    v_inn2_id            UUID := '44444444-dddd-4444-8444-000000000002';
    v_delivery_inn1_id  public.deliveries.innings_id%TYPE;
    v_delivery_inn2_id  public.deliveries.innings_id%TYPE;

    -- Deterministic delivery IDs (1..12)
    v_d1  UUID := '55555555-eeee-4555-8555-000000000001';
    v_d2  UUID := '55555555-eeee-4555-8555-000000000002';
    v_d3  UUID := '55555555-eeee-4555-8555-000000000003';
    v_d4  UUID := '55555555-eeee-4555-8555-000000000004';
    v_d5  UUID := '55555555-eeee-4555-8555-000000000005';
    v_d6  UUID := '55555555-eeee-4555-8555-000000000006';
    v_d7  UUID := '55555555-eeee-4555-8555-000000000007';
    v_d8  UUID := '55555555-eeee-4555-8555-000000000008';
    v_d9  UUID := '55555555-eeee-4555-8555-000000000009';
    v_d10 UUID := '55555555-eeee-4555-8555-000000000010';
    v_d11 UUID := '55555555-eeee-4555-8555-000000000011';
    v_d12 UUID := '55555555-eeee-4555-8555-000000000012';

    v_has_total_balls BOOLEAN;
BEGIN
    IF v_reviewer_phone !~ '^\+91[0-9]{10}$' THEN
        RAISE EXCEPTION 'Set v_reviewer_phone to the dedicated fictional +91 reviewer test number before running this fixture.';
    END IF;

    -- 1. Look up existing reviewer profile created via first app login
    SELECT id INTO v_profile_id
    FROM public.profiles
    WHERE phone_normalized = v_reviewer_phone
      AND lower(trim(display_name)) = 'turfscore reviewer'
      AND deleted_at IS NULL
    LIMIT 1
    FOR UPDATE;

    IF v_profile_id IS NULL THEN
        RAISE EXCEPTION 'No active reviewer profile found. Sign in once with the dedicated Firebase test number and complete Profile Setup before running this fixture.';
    END IF;

    -- 2. Look up canonical player claimed by this reviewer profile
    SELECT id INTO v_reviewer_player_id
    FROM public.players
    WHERE claimed_by_profile_id = v_profile_id
      AND deleted_at IS NULL
    LIMIT 1;

    IF v_reviewer_player_id IS NULL THEN
        RAISE EXCEPTION 'No canonical player found for the reviewer profile. Complete Profile Setup in the app first.';
    END IF;

    -- Staging and production can use different types for the delivery innings
    -- reference. Assign the UUIDs to variables of the actual column type.
    v_delivery_inn1_id := v_inn1_id;
    v_delivery_inn2_id := v_inn2_id;

    -- Never adopt deterministic fixture IDs belonging to another account.
    IF EXISTS (SELECT 1 FROM public.players
        WHERE id IN (v_p_teammate_1, v_p_teammate_2, v_p_opp_1, v_p_opp_2, v_p_opp_3)
          AND (created_by_profile_id IS DISTINCT FROM v_profile_id
               OR claimed_by_profile_id IS NOT NULL))
      OR EXISTS (SELECT 1 FROM public.teams
        WHERE id IN (v_team_hawks, v_team_strikers)
          AND owner_profile_id IS DISTINCT FROM v_profile_id)
      OR EXISTS (SELECT 1 FROM public.matches
        WHERE id IN (v_completed_match_id, v_draft_match_id)
          AND created_by_profile_id IS DISTINCT FROM v_profile_id)
      OR EXISTS (SELECT 1 FROM public.innings
        WHERE id IN (v_inn1_id, v_inn2_id)
          AND match_id IS DISTINCT FROM v_completed_match_id)
      OR EXISTS (SELECT 1 FROM public.deliveries
        WHERE id IN (v_d1, v_d2, v_d3, v_d4, v_d5, v_d6, v_d7, v_d8, v_d9, v_d10, v_d11, v_d12)
          AND match_id IS DISTINCT FROM v_completed_match_id)
    THEN
        RAISE EXCEPTION 'Reviewer sample IDs are already associated with unrelated records.';
    END IF;

    -- 3. Upsert sample teammates and opponents (phone_normalized = NULL to avoid real-user phone collisions)
    INSERT INTO public.players (
        id, display_name, phone_normalized, claimed_by_profile_id, created_by_profile_id,
        role, batting_style, bowling_style, jersey_number, deleted_at
    ) VALUES
        (v_p_teammate_1, 'Arjun Mehta',    NULL, NULL, v_profile_id, 'batter',       'rightHand', 'rightArmSpin', '18', NULL),
        (v_p_teammate_2, 'Karthik Rao',    NULL, NULL, v_profile_id, 'wicketKeeper', 'leftHand',  'rightArmFast', '7',  NULL),
        (v_p_opp_1,      'Vikram Nair',    NULL, NULL, v_profile_id, 'batter',       'rightHand', 'rightArmFast', '45', NULL),
        (v_p_opp_2,      'Rohan Verma',    NULL, NULL, v_profile_id, 'allRounder',   'leftHand',  'leftArmSpin',  '33', NULL),
        (v_p_opp_3,      'Siddharth Iyer', NULL, NULL, v_profile_id, 'bowler',       'rightHand', 'rightArmFast', '93', NULL)
    ON CONFLICT (id) DO UPDATE SET
        display_name = EXCLUDED.display_name,
        created_by_profile_id = EXCLUDED.created_by_profile_id,
        role = EXCLUDED.role,
        batting_style = EXCLUDED.batting_style,
        bowling_style = EXCLUDED.bowling_style,
        jersey_number = EXCLUDED.jersey_number,
        deleted_at = NULL,
        updated_at = NOW();

    -- 4. Upsert sample teams owned by reviewer
    INSERT INTO public.teams (
        id, name, short_name, city, color, default_captain_id, owner_profile_id, deleted_at
    ) VALUES
        (v_team_hawks,    'Turf Hawks',     'THK', 'Bengaluru', '#0D6EFD', v_reviewer_player_id, v_profile_id, NULL),
        (v_team_strikers, 'Metro Strikers', 'MST', 'Bengaluru', '#198754', v_p_opp_1,            v_profile_id, NULL)
    ON CONFLICT (id) DO UPDATE SET
        name = EXCLUDED.name,
        short_name = EXCLUDED.short_name,
        city = EXCLUDED.city,
        color = EXCLUDED.color,
        default_captain_id = EXCLUDED.default_captain_id,
        owner_profile_id = EXCLUDED.owner_profile_id,
        deleted_at = NULL,
        updated_at = NOW();

    -- 5. Upsert team memberships
    INSERT INTO public.team_players (
        team_id, player_id, is_captain, is_active, deleted_at
    ) VALUES
        (v_team_hawks,    v_reviewer_player_id, TRUE,  TRUE, NULL),
        (v_team_hawks,    v_p_teammate_1,       FALSE, TRUE, NULL),
        (v_team_hawks,    v_p_teammate_2,       FALSE, TRUE, NULL),
        (v_team_strikers, v_p_opp_1,            TRUE,  TRUE, NULL),
        (v_team_strikers, v_p_opp_2,            FALSE, TRUE, NULL),
        (v_team_strikers, v_p_opp_3,            FALSE, TRUE, NULL)
    ON CONFLICT (team_id, player_id) DO UPDATE SET
        is_captain = EXCLUDED.is_captain,
        is_active = TRUE,
        deleted_at = NULL;

    -- 6. Upsert completed 1-over sample match (populates Match History, Scorecard, PDF, My Statistics)
    INSERT INTO public.matches (
        id, match_name, team1_id, team2_id, format, total_overs, balls_per_over,
        max_overs_per_bowler, allow_consecutive_overs, venue_name,
        toss_winner_team_id, toss_decision, toss_calling_team_id, toss_call, coin_result,
        team_a_captain_id, team_b_captain_id, team_a_wicketkeeper_id, team_b_wicketkeeper_id,
        status, created_by_profile_id, winner_team_id, loser_team_id,
        result_type, result_text, ended_manually, ended_at, deleted_at
    ) VALUES (
        v_completed_match_id,
        'Turf Hawks vs Metro Strikers',
        v_team_hawks,
        v_team_strikers,
        'custom',
        1,
        6,
        1,
        FALSE,
        'Indiranagar Turf Arena',
        v_team_hawks,
        'BAT',
        v_team_strikers,
        'HEADS',
        'TAILS',
        v_reviewer_player_id,
        v_p_opp_1,
        v_p_teammate_2,
        v_p_opp_2,
        'completed',
        v_profile_id,
        v_team_hawks,
        v_team_strikers,
        'normal',
        'Turf Hawks won by 6 runs',
        FALSE,
        NOW() - INTERVAL '1 day',
        NULL
    )
    ON CONFLICT (id) DO UPDATE SET
        match_name = EXCLUDED.match_name,
        team1_id = EXCLUDED.team1_id,
        team2_id = EXCLUDED.team2_id,
        format = EXCLUDED.format,
        total_overs = EXCLUDED.total_overs,
        balls_per_over = EXCLUDED.balls_per_over,
        status = 'completed',
        created_by_profile_id = EXCLUDED.created_by_profile_id,
        winner_team_id = EXCLUDED.winner_team_id,
        loser_team_id = EXCLUDED.loser_team_id,
        result_type = EXCLUDED.result_type,
        result_text = EXCLUDED.result_text,
        ended_manually = FALSE,
        ended_at = EXCLUDED.ended_at,
        deleted_at = NULL,
        updated_at = NOW();

    -- 7. Upsert draft match (allows reviewer to immediately tap into match scoring flow)
    INSERT INTO public.matches (
        id, match_name, team1_id, team2_id, format, total_overs, balls_per_over,
        max_overs_per_bowler, allow_consecutive_overs, venue_name,
        team_a_captain_id, team_b_captain_id, team_a_wicketkeeper_id, team_b_wicketkeeper_id,
        status, created_by_profile_id, deleted_at
    ) VALUES (
        v_draft_match_id,
        'Evening Turf Practice T10',
        v_team_hawks,
        v_team_strikers,
        't10',
        10,
        6,
        2,
        FALSE,
        'Koramangala Box Turf',
        v_reviewer_player_id,
        v_p_opp_1,
        v_p_teammate_2,
        v_p_opp_2,
        'draft',
        v_profile_id,
        NULL
    )
    ON CONFLICT (id) DO UPDATE SET
        match_name = EXCLUDED.match_name,
        status = 'draft',
        created_by_profile_id = EXCLUDED.created_by_profile_id,
        deleted_at = NULL,
        updated_at = NOW();

    -- 8. Upsert match_players for completed match
    INSERT INTO public.match_players (
        match_id, player_id, team_id, is_playing_xi, is_captain, is_wicket_keeper, deleted_at
    ) VALUES
        (v_completed_match_id, v_reviewer_player_id, v_team_hawks,    TRUE, TRUE,  FALSE, NULL),
        (v_completed_match_id, v_p_teammate_1,       v_team_hawks,    TRUE, FALSE, FALSE, NULL),
        (v_completed_match_id, v_p_teammate_2,       v_team_hawks,    TRUE, FALSE, TRUE,  NULL),
        (v_completed_match_id, v_p_opp_1,            v_team_strikers, TRUE, TRUE,  FALSE, NULL),
        (v_completed_match_id, v_p_opp_2,            v_team_strikers, TRUE, FALSE, TRUE,  NULL),
        (v_completed_match_id, v_p_opp_3,            v_team_strikers, TRUE, FALSE, FALSE, NULL)
    ON CONFLICT (match_id, player_id) DO UPDATE SET
        team_id = EXCLUDED.team_id,
        is_playing_xi = TRUE,
        is_captain = EXCLUDED.is_captain,
        is_wicket_keeper = EXCLUDED.is_wicket_keeper,
        deleted_at = NULL,
        updated_at = NOW();

    -- 9. Upsert innings for completed match (17/1 in 1.0 ov vs 11/1 in 1.0 ov)
    INSERT INTO public.innings (
        id, match_id, innings_number, batting_team_id, bowling_team_id,
        total_runs, total_wickets, total_overs, status,
        opening_striker_id, opening_non_striker_id, opening_bowler_id, deleted_at
    ) VALUES
        (v_inn1_id, v_completed_match_id, 1, v_team_hawks, v_team_strikers,
         17, 1, 1.0, 'completed', v_reviewer_player_id, v_p_teammate_1, v_p_opp_3, NULL),
        (v_inn2_id, v_completed_match_id, 2, v_team_strikers, v_team_hawks,
         11, 1, 1.0, 'completed', v_p_opp_1, v_p_opp_2, v_reviewer_player_id, NULL)
    ON CONFLICT (id) DO UPDATE SET
        total_runs = EXCLUDED.total_runs,
        total_wickets = EXCLUDED.total_wickets,
        total_overs = EXCLUDED.total_overs,
        status = 'completed',
        opening_striker_id = EXCLUDED.opening_striker_id,
        opening_non_striker_id = EXCLUDED.opening_non_striker_id,
        opening_bowler_id = EXCLUDED.opening_bowler_id,
        deleted_at = NULL,
        updated_at = NOW();

    SELECT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'innings' AND column_name = 'total_balls'
    ) INTO v_has_total_balls;

    IF v_has_total_balls THEN
        EXECUTE 'UPDATE public.innings SET total_balls = 6 WHERE id IN ($1, $2)'
        USING v_inn1_id, v_inn2_id;
    END IF;

    -- 10. Reset and insert exact 12 deliveries for the completed match
    DELETE FROM public.deliveries WHERE match_id = v_completed_match_id;

    INSERT INTO public.deliveries (
        id, match_id, innings_id, over_number, ball_number, event_sequence, sequence_in_over,
        striker_id, non_striker_id, bowler_id,
        runs_batter, extras_type, extras_runs, wide_runs, no_ball_runs, bye_runs, leg_bye_runs, penalty_runs,
        is_legal, is_boundary_four, is_boundary_six,
        wicket_type, dismissed_player_id, fielder_id,
        scorer_device_id, created_at, deleted_at
    ) VALUES
        -- Innings 1 (Turf Hawks batting: 17/1 in 1.0 over; Reviewer 13* off 4 balls)
        (v_d1,  v_completed_match_id, v_delivery_inn1_id, 0, 1, 1,  1, v_reviewer_player_id, v_p_teammate_1,       v_p_opp_3, 4, 'none', 0, 0, 0, 0, 0, 0, TRUE, TRUE,  FALSE, NULL,     NULL,           NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '1 minute',  NULL),
        (v_d2,  v_completed_match_id, v_delivery_inn1_id, 0, 2, 2,  2, v_reviewer_player_id, v_p_teammate_1,       v_p_opp_3, 6, 'none', 0, 0, 0, 0, 0, 0, TRUE, FALSE, TRUE,  NULL,     NULL,           NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '2 minutes', NULL),
        (v_d3,  v_completed_match_id, v_delivery_inn1_id, 0, 3, 3,  3, v_reviewer_player_id, v_p_teammate_1,       v_p_opp_3, 2, 'none', 0, 0, 0, 0, 0, 0, TRUE, FALSE, FALSE, NULL,     NULL,           NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '3 minutes', NULL),
        (v_d4,  v_completed_match_id, v_delivery_inn1_id, 0, 4, 4,  4, v_reviewer_player_id, v_p_teammate_1,       v_p_opp_3, 1, 'none', 0, 0, 0, 0, 0, 0, TRUE, FALSE, FALSE, NULL,     NULL,           NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '4 minutes', NULL),
        (v_d5,  v_completed_match_id, v_delivery_inn1_id, 0, 5, 5,  5, v_p_teammate_1,       v_reviewer_player_id, v_p_opp_3, 4, 'none', 0, 0, 0, 0, 0, 0, TRUE, TRUE,  FALSE, NULL,     NULL,           NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '5 minutes', NULL),
        (v_d6,  v_completed_match_id, v_delivery_inn1_id, 0, 6, 6,  6, v_p_teammate_1,       v_reviewer_player_id, v_p_opp_3, 0, 'none', 0, 0, 0, 0, 0, 0, TRUE, FALSE, FALSE, 'bowled', v_p_teammate_1, NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '6 minutes', NULL),

        -- Innings 2 (Metro Strikers batting: 11/1 in 1.0 over; Reviewer 1.0-0-11-1)
        (v_d7,  v_completed_match_id, v_delivery_inn2_id, 0, 1, 7,  1, v_p_opp_1,            v_p_opp_2,            v_reviewer_player_id, 4, 'none', 0, 0, 0, 0, 0, 0, TRUE, TRUE,  FALSE, NULL,     NULL,      NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '10 minutes', NULL),
        (v_d8,  v_completed_match_id, v_delivery_inn2_id, 0, 2, 8,  2, v_p_opp_1,            v_p_opp_2,            v_reviewer_player_id, 1, 'none', 0, 0, 0, 0, 0, 0, TRUE, FALSE, FALSE, NULL,     NULL,      NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '11 minutes', NULL),
        (v_d9,  v_completed_match_id, v_delivery_inn2_id, 0, 3, 9,  3, v_p_opp_2,            v_p_opp_1,            v_reviewer_player_id, 0, 'none', 0, 0, 0, 0, 0, 0, TRUE, FALSE, FALSE, 'caught', v_p_opp_2, v_p_teammate_1, 'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '12 minutes', NULL),
        (v_d10, v_completed_match_id, v_delivery_inn2_id, 0, 4, 10, 4, v_p_opp_3,            v_p_opp_1,            v_reviewer_player_id, 6, 'none', 0, 0, 0, 0, 0, 0, TRUE, FALSE, TRUE,  NULL,     NULL,      NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '13 minutes', NULL),
        (v_d11, v_completed_match_id, v_delivery_inn2_id, 0, 5, 11, 5, v_p_opp_3,            v_p_opp_1,            v_reviewer_player_id, 0, 'none', 0, 0, 0, 0, 0, 0, TRUE, FALSE, FALSE, NULL,     NULL,      NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '14 minutes', NULL),
        (v_d12, v_completed_match_id, v_delivery_inn2_id, 0, 6, 12, 6, v_p_opp_3,            v_p_opp_1,            v_reviewer_player_id, 0, 'none', 0, 0, 0, 0, 0, 0, TRUE, FALSE, FALSE, NULL,     NULL,      NULL,           'reviewer_seed', NOW() - INTERVAL '1 day' + INTERVAL '15 minutes', NULL);

    -- 11. Upsert sample notifications so notification badge & feed are populated
    IF to_regclass('public.notifications') IS NOT NULL THEN
        INSERT INTO public.notifications (
            recipient_profile_id, notification_type, title, body, data,
            reference_id, reference_type, is_read, read_at, idempotency_key
        ) VALUES
            (
                v_profile_id,
                'match_completed',
                'Match Completed',
                'Turf Hawks won by 6 runs against Metro Strikers.',
                jsonb_build_object('match_id', v_completed_match_id, 'route', '/matches'),
                v_completed_match_id::text,
                'match',
                FALSE,
                NULL,
                'reviewer_seed_match_completed_' || v_profile_id::text
            ),
            (
                v_profile_id,
                'system_alert',
                'Welcome to TurfScore',
                'Your sample teams, completed scorecard, and statistics are synced.',
                jsonb_build_object('route', '/profile/stats'),
                v_profile_id::text,
                'profile',
                FALSE,
                NULL,
                'reviewer_seed_welcome_' || v_profile_id::text
            )
        ON CONFLICT (idempotency_key) DO UPDATE SET
            title = EXCLUDED.title,
            body = EXCLUDED.body,
            data = EXCLUDED.data,
            is_read = FALSE,
            read_at = NULL;
    END IF;

    RAISE NOTICE 'Seeded synthetic Google Play reviewer sample data.';
END $$;

COMMIT;
