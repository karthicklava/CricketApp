-- Team membership rows do not have a role column.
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

-- The Edge Function uses the server role to read notifications and retire stale tokens.
GRANT SELECT (id, recipient_profile_id, title, body, notification_type, reference_id, reference_type)
ON public.notifications TO service_role;

GRANT SELECT (id, profile_id, fcm_token, is_active), UPDATE (is_active, updated_at)
ON public.user_devices TO service_role;

NOTIFY pgrst, 'reload schema';
