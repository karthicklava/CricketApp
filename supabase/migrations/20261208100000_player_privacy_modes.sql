-- Record whether an uploaded player entry uses the normal player flow or the
-- known-minor privacy path. Existing cloud rows default to the normal flow;
-- this migration does not upload or otherwise rewrite their data.
ALTER TABLE public.players
  ADD COLUMN IF NOT EXISTS identity_privacy TEXT NOT NULL DEFAULT 'standard';

ALTER TABLE public.players
  DROP CONSTRAINT IF EXISTS players_identity_privacy_allowed;

ALTER TABLE public.players
  ADD CONSTRAINT players_identity_privacy_allowed
  CHECK (identity_privacy IN ('standard', 'adult', 'known_minor'));

ALTER TABLE public.players
  DROP CONSTRAINT IF EXISTS players_known_minor_identity_minimized;

ALTER TABLE public.players
  ADD CONSTRAINT players_known_minor_identity_minimized
  CHECK (
    identity_privacy <> 'known_minor'
    OR (
      display_name LIKE 'Private Player%'
      AND phone_normalized IS NULL
      AND jersey_number IS NULL
    )
  );

COMMENT ON COLUMN public.players.identity_privacy IS
  'standard is the normal entry path and is not age verification; known_minor requires minimized identity. Legacy local-only classifications are not uploaded.';
