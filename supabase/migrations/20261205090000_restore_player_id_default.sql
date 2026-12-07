BEGIN;

-- Canonical signup omits the ID when inserting a new player. Restore the
-- UUID default present in staging and leave all existing IDs unchanged.
ALTER TABLE public.players ALTER COLUMN id SET DEFAULT gen_random_uuid();

COMMIT;
