BEGIN;

-- The notification feed reads rows directly. Its existing SELECT policy
-- restricts results to the caller's profile. Mark-as-read uses an existing RPC.
REVOKE ALL ON TABLE public.notifications FROM PUBLIC, anon;
GRANT SELECT ON TABLE public.notifications TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
