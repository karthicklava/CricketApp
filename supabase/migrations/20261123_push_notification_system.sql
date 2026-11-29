-- ============================================================================
-- TurfScore: Push Notification System & Device Management Migration
-- Tables: user_devices, notifications, notification_preferences
-- Security: Strict RLS with current_profile_id() isolation, idempotent triggers & RPCs
-- ============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 1. TABLE DEFINITIONS
-- ============================================================================

-- Table 1: user_devices (Stores FCM device registration tokens)
CREATE TABLE IF NOT EXISTS public.user_devices (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    profile_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    fcm_token TEXT NOT NULL UNIQUE,
    platform TEXT NOT NULL CHECK (platform IN ('android', 'ios', 'web', 'unknown')),
    device_id TEXT,
    app_version TEXT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Table 2: notifications (In-app notifications and notification history)
CREATE TABLE IF NOT EXISTS public.notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    recipient_profile_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    notification_type TEXT NOT NULL CHECK (
        notification_type IN (
            'team_player_added',
            'match_completed',
            'match_reminder',
            'player_milestone',
            'system_alert'
        )
    ),
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    data JSONB NOT NULL DEFAULT '{}'::jsonb,
    reference_id TEXT,
    reference_type TEXT,
    is_read BOOLEAN NOT NULL DEFAULT false,
    read_at TIMESTAMPTZ,
    idempotency_key TEXT UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Table 3: notification_preferences (Per-user preference toggles)
CREATE TABLE IF NOT EXISTS public.notification_preferences (
    profile_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
    team_notifications BOOLEAN NOT NULL DEFAULT true,
    match_notifications BOOLEAN NOT NULL DEFAULT true,
    match_reminders BOOLEAN NOT NULL DEFAULT true,
    player_activity_notifications BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- 2. INDEXES FOR HIGH-EFFICIENCY LOOKUPS & UNREAD COUNTS
-- ============================================================================
CREATE INDEX IF NOT EXISTS idx_user_devices_profile ON public.user_devices(profile_id) WHERE is_active = true;
CREATE INDEX IF NOT EXISTS idx_user_devices_token ON public.user_devices(fcm_token);
CREATE INDEX IF NOT EXISTS idx_notifications_recipient_unread ON public.notifications(recipient_profile_id, created_at DESC) WHERE is_read = false;
CREATE INDEX IF NOT EXISTS idx_notifications_recipient_all ON public.notifications(recipient_profile_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notifications_idempotency ON public.notifications(idempotency_key);

-- Timestamp triggers
DROP TRIGGER IF EXISTS trg_user_devices_updated_at ON public.user_devices;
CREATE TRIGGER trg_user_devices_updated_at
    BEFORE UPDATE ON public.user_devices
    FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

DROP TRIGGER IF EXISTS trg_notification_preferences_updated_at ON public.notification_preferences;
CREATE TRIGGER trg_notification_preferences_updated_at
    BEFORE UPDATE ON public.notification_preferences
    FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();

-- ============================================================================
-- 3. ROW-LEVEL SECURITY (RLS) POLICIES
-- Zero-leakage: Users can only see and mutate their own devices, notifications and preferences
-- ============================================================================
ALTER TABLE public.user_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_preferences ENABLE ROW LEVEL SECURITY;

-- Policies for user_devices
DROP POLICY IF EXISTS "user_devices_select_own" ON public.user_devices;
CREATE POLICY "user_devices_select_own" ON public.user_devices
    FOR SELECT TO authenticated
    USING (profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "user_devices_insert_own" ON public.user_devices;
CREATE POLICY "user_devices_insert_own" ON public.user_devices
    FOR INSERT TO authenticated
    WITH CHECK (profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "user_devices_update_own" ON public.user_devices;
CREATE POLICY "user_devices_update_own" ON public.user_devices
    FOR UPDATE TO authenticated
    USING (profile_id = public.current_profile_id())
    WITH CHECK (profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "user_devices_delete_own" ON public.user_devices;
CREATE POLICY "user_devices_delete_own" ON public.user_devices
    FOR DELETE TO authenticated
    USING (profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "user_devices_service_role" ON public.user_devices;
CREATE POLICY "user_devices_service_role" ON public.user_devices
    FOR ALL TO service_role
    USING (true)
    WITH CHECK (true);

-- Policies for notifications
DROP POLICY IF EXISTS "notifications_select_own" ON public.notifications;
CREATE POLICY "notifications_select_own" ON public.notifications
    FOR SELECT TO authenticated
    USING (recipient_profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "notifications_update_own" ON public.notifications;
CREATE POLICY "notifications_update_own" ON public.notifications
    FOR UPDATE TO authenticated
    USING (recipient_profile_id = public.current_profile_id())
    WITH CHECK (recipient_profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "notifications_delete_own" ON public.notifications;
CREATE POLICY "notifications_delete_own" ON public.notifications
    FOR DELETE TO authenticated
    USING (recipient_profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "notifications_service_role" ON public.notifications;
CREATE POLICY "notifications_service_role" ON public.notifications
    FOR ALL TO service_role
    USING (true)
    WITH CHECK (true);

-- Policies for notification_preferences
DROP POLICY IF EXISTS "notification_preferences_select_own" ON public.notification_preferences;
CREATE POLICY "notification_preferences_select_own" ON public.notification_preferences
    FOR SELECT TO authenticated
    USING (profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "notification_preferences_insert_own" ON public.notification_preferences;
CREATE POLICY "notification_preferences_insert_own" ON public.notification_preferences
    FOR INSERT TO authenticated
    WITH CHECK (profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "notification_preferences_update_own" ON public.notification_preferences;
CREATE POLICY "notification_preferences_update_own" ON public.notification_preferences
    FOR UPDATE TO authenticated
    USING (profile_id = public.current_profile_id())
    WITH CHECK (profile_id = public.current_profile_id());

DROP POLICY IF EXISTS "notification_preferences_service_role" ON public.notification_preferences;
CREATE POLICY "notification_preferences_service_role" ON public.notification_preferences
    FOR ALL TO service_role
    USING (true)
    WITH CHECK (true);

-- ============================================================================
-- 4. RPC FUNCTIONS FOR SECURE CLIENT INTEGRATION
-- ============================================================================

-- RPC 1: Register or Refresh Device Token
CREATE OR REPLACE FUNCTION public.register_device_token_rpc(
    p_fcm_token TEXT,
    p_platform TEXT,
    p_device_id TEXT DEFAULT NULL,
    p_app_version TEXT DEFAULT NULL
)
RETURNS JSONB AS $$
DECLARE
    v_profile_id UUID;
    v_device_record public.user_devices%ROWTYPE;
BEGIN
    v_profile_id := public.current_profile_id();
    IF v_profile_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required to register device token'
            USING ERRCODE = 'P0001';
    END IF;

    IF p_fcm_token IS NULL OR trim(p_fcm_token) = '' THEN
        RAISE EXCEPTION 'FCM token cannot be empty'
            USING ERRCODE = '22000';
    END IF;

    -- Upsert device token
    INSERT INTO public.user_devices (
        profile_id,
        fcm_token,
        platform,
        device_id,
        app_version,
        is_active,
        last_seen_at,
        updated_at
    )
    VALUES (
        v_profile_id,
        trim(p_fcm_token),
        COALESCE(p_platform, 'unknown'),
        p_device_id,
        p_app_version,
        true,
        NOW(),
        NOW()
    )
    ON CONFLICT (fcm_token) DO UPDATE SET
        profile_id = EXCLUDED.profile_id,
        platform = EXCLUDED.platform,
        device_id = COALESCE(EXCLUDED.device_id, public.user_devices.device_id),
        app_version = COALESCE(EXCLUDED.app_version, public.user_devices.app_version),
        is_active = true,
        last_seen_at = NOW(),
        updated_at = NOW()
    RETURNING * INTO v_device_record;

    -- Ensure preferences record exists for the user
    INSERT INTO public.notification_preferences (profile_id)
    VALUES (v_profile_id)
    ON CONFLICT (profile_id) DO NOTHING;

    RETURN jsonb_build_object(
        'success', true,
        'device_id', v_device_record.id,
        'profile_id', v_device_record.profile_id,
        'is_active', v_device_record.is_active
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

-- RPC 2: Deactivate Device Token (on sign-out or token invalidation)
CREATE OR REPLACE FUNCTION public.deactivate_device_token_rpc(
    p_fcm_token TEXT
)
RETURNS JSONB AS $$
DECLARE
    v_updated_count INT;
    v_profile_id UUID := public.current_profile_id();
BEGIN
    IF v_profile_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required to deactivate device token'
            USING ERRCODE = '42501';
    END IF;

    IF p_fcm_token IS NULL OR trim(p_fcm_token) = '' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Token is empty');
    END IF;

    UPDATE public.user_devices
    SET is_active = false,
        updated_at = NOW()
    WHERE fcm_token = trim(p_fcm_token)
      AND profile_id = v_profile_id;

    GET DIAGNOSTICS v_updated_count = ROW_COUNT;

    RETURN jsonb_build_object(
        'success', true,
        'deactivated_count', v_updated_count
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

-- RPC 3: Get Unread Notification Count
CREATE OR REPLACE FUNCTION public.get_unread_notification_count_rpc()
RETURNS INT AS $$
DECLARE
    v_profile_id UUID;
    v_count INT;
BEGIN
    v_profile_id := public.current_profile_id();
    IF v_profile_id IS NULL THEN
        RETURN 0;
    END IF;

    SELECT COUNT(*)
    INTO v_count
    FROM public.notifications
    WHERE recipient_profile_id = v_profile_id
      AND is_read = false;

    RETURN COALESCE(v_count, 0);
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp;

-- RPC 4: Mark Notifications as Read
CREATE OR REPLACE FUNCTION public.mark_notification_read_rpc(
    p_notification_id UUID DEFAULT NULL,
    p_mark_all BOOLEAN DEFAULT false
)
RETURNS JSONB AS $$
DECLARE
    v_profile_id UUID;
    v_affected INT;
BEGIN
    v_profile_id := public.current_profile_id();
    IF v_profile_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'P0001';
    END IF;

    IF p_mark_all THEN
        UPDATE public.notifications
        SET is_read = true,
            read_at = NOW()
        WHERE recipient_profile_id = v_profile_id
          AND is_read = false;
        GET DIAGNOSTICS v_affected = ROW_COUNT;
    ELSE
        IF p_notification_id IS NULL THEN
            RETURN jsonb_build_object('success', false, 'error', 'Notification ID required');
        END IF;

        UPDATE public.notifications
        SET is_read = true,
            read_at = NOW()
        WHERE id = p_notification_id
          AND recipient_profile_id = v_profile_id;
        GET DIAGNOSTICS v_affected = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'affected_count', v_affected
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

-- RPC 5: Internal Notification Dispatcher with Preference Checking
CREATE OR REPLACE FUNCTION public.dispatch_notification_event(
    p_recipient_profile_id UUID,
    p_type TEXT,
    p_title TEXT,
    p_body TEXT,
    p_data JSONB DEFAULT '{}'::jsonb,
    p_reference_id TEXT DEFAULT NULL,
    p_reference_type TEXT DEFAULT NULL,
    p_idempotency_key TEXT DEFAULT NULL
)
RETURNS UUID AS $$
DECLARE
    v_prefs public.notification_preferences%ROWTYPE;
    v_allowed BOOLEAN := true;
    v_new_id UUID;
BEGIN
    -- Check user preferences
    SELECT * INTO v_prefs
    FROM public.notification_preferences
    WHERE profile_id = p_recipient_profile_id;

    IF FOUND THEN
        IF p_type = 'team_player_added' AND NOT v_prefs.team_notifications THEN
            v_allowed := false;
        ELSIF p_type = 'match_completed' AND NOT v_prefs.match_notifications THEN
            v_allowed := false;
        ELSIF p_type = 'match_reminder' AND NOT v_prefs.match_reminders THEN
            v_allowed := false;
        ELSIF p_type = 'player_milestone' AND NOT v_prefs.player_activity_notifications THEN
            v_allowed := false;
        END IF;
    END IF;

    IF NOT v_allowed THEN
        RETURN NULL;
    END IF;

    INSERT INTO public.notifications (
        recipient_profile_id,
        notification_type,
        title,
        body,
        data,
        reference_id,
        reference_type,
        idempotency_key
    )
    VALUES (
        p_recipient_profile_id,
        p_type,
        p_title,
        p_body,
        COALESCE(p_data, '{}'::jsonb),
        p_reference_id,
        p_reference_type,
        p_idempotency_key
    )
    ON CONFLICT (idempotency_key) DO NOTHING
    RETURNING id INTO v_new_id;

    RETURN v_new_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

-- ============================================================================
-- 5. AUTOMATIC DATABASE TRIGGERS
-- ============================================================================

-- Trigger Handler 1: Notify Player Added to Team
CREATE OR REPLACE FUNCTION public.trg_fn_notify_team_player_added()
RETURNS TRIGGER AS $$
DECLARE
    v_claimed_profile_id UUID;
    v_team_name TEXT;
    v_team_id TEXT;
    v_actor_profile_id UUID;
BEGIN
    -- Resolve if added player is claimed by an authenticated profile
    SELECT claimed_by_profile_id
    INTO v_claimed_profile_id
    FROM public.players
    WHERE id = NEW.player_id;

    v_actor_profile_id := public.current_profile_id();

    -- Only notify if player has a claimed profile and is not the actor adding them
    IF v_claimed_profile_id IS NOT NULL AND (v_actor_profile_id IS NULL OR v_claimed_profile_id != v_actor_profile_id) THEN
        SELECT name, id::TEXT
        INTO v_team_name, v_team_id
        FROM public.teams
        WHERE id = NEW.team_id;

        PERFORM public.dispatch_notification_event(
            p_recipient_profile_id := v_claimed_profile_id,
            p_type := 'team_player_added',
            p_title := 'Added to Team',
            p_body := 'You have been added to team ' || COALESCE(v_team_name, 'a cricket team') || '.',
            p_data := jsonb_build_object(
                'team_id', NEW.team_id,
                'team_name', v_team_name,
                'role', NEW.role,
                'route', '/teams'
            ),
            p_reference_id := NEW.team_id::TEXT,
            p_reference_type := 'team',
            p_idempotency_key := 'team_add_' || NEW.team_id::TEXT || '_' || NEW.player_id::TEXT
        );
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

DROP TRIGGER IF EXISTS trg_notify_team_player_added ON public.team_players;
CREATE TRIGGER trg_notify_team_player_added
    AFTER INSERT ON public.team_players
    FOR EACH ROW EXECUTE FUNCTION public.trg_fn_notify_team_player_added();

-- Trigger Handler 2: Notify Players When Match is Completed
CREATE OR REPLACE FUNCTION public.trg_fn_notify_match_completed()
RETURNS TRIGGER AS $$
DECLARE
    v_player_rec RECORD;
    v_team_a_name TEXT;
    v_team_b_name TEXT;
    v_title TEXT;
    v_body TEXT;
BEGIN
    -- Only trigger on transition to completed status
    IF (OLD.status IS DISTINCT FROM 'completed') AND (NEW.status = 'completed') THEN
        -- Resolve team names
        SELECT name INTO v_team_a_name FROM public.teams WHERE id = NEW.team_a_id;
        SELECT name INTO v_team_b_name FROM public.teams WHERE id = NEW.team_b_id;

        v_title := 'Match Completed';
        v_body := COALESCE(v_team_a_name, 'Team 1') || ' vs ' || COALESCE(v_team_b_name, 'Team 2') || ' match is finished.';

        -- Find all claimed players who participated in the match
        FOR v_player_rec IN
            SELECT DISTINCT p.claimed_by_profile_id
            FROM public.match_players mp
            JOIN public.players p ON p.id = mp.player_id
            WHERE mp.match_id = NEW.id
              AND p.claimed_by_profile_id IS NOT NULL
        LOOP
            PERFORM public.dispatch_notification_event(
                p_recipient_profile_id := v_player_rec.claimed_by_profile_id,
                p_type := 'match_completed',
                p_title := v_title,
                p_body := v_body,
                p_data := jsonb_build_object(
                    'match_id', NEW.id,
                    'team_a_name', v_team_a_name,
                    'team_b_name', v_team_b_name,
                    'route', '/matches/history/' || NEW.id::TEXT
                ),
                p_reference_id := NEW.id::TEXT,
                p_reference_type := 'match',
                p_idempotency_key := 'match_done_' || NEW.id::TEXT || '_' || v_player_rec.claimed_by_profile_id::TEXT
            );
        END LOOP;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

DROP TRIGGER IF EXISTS trg_notify_match_completed ON public.matches;
CREATE TRIGGER trg_notify_match_completed
    AFTER UPDATE ON public.matches
    FOR EACH ROW EXECUTE FUNCTION public.trg_fn_notify_match_completed();

-- PostgreSQL functions can inherit EXECUTE from PUBLIC by default.
REVOKE ALL ON FUNCTION public.dispatch_notification_event(UUID, TEXT, TEXT, TEXT, JSONB, TEXT, TEXT, TEXT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dispatch_notification_event(UUID, TEXT, TEXT, TEXT, JSONB, TEXT, TEXT, TEXT)
    TO service_role;

REVOKE ALL ON FUNCTION public.register_device_token_rpc(TEXT, TEXT, TEXT, TEXT),
    public.deactivate_device_token_rpc(TEXT),
    public.get_unread_notification_count_rpc(),
    public.mark_notification_read_rpc(UUID, BOOLEAN)
    FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.register_device_token_rpc(TEXT, TEXT, TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.deactivate_device_token_rpc(TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_unread_notification_count_rpc() TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_notification_read_rpc(UUID, BOOLEAN) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
