BEGIN;

-- The existing RLS policies restrict these operations to the caller's profile.
REVOKE ALL ON TABLE public.notification_preferences FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE ON TABLE public.notification_preferences TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
