BEGIN;

CREATE TABLE turfscore_deletion.archived_matches (
  match_id uuid PRIMARY KEY REFERENCES public.matches(id) ON DELETE RESTRICT,
  archived_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE turfscore_deletion.archived_matches ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE turfscore_deletion.archived_matches FROM PUBLIC, anon, authenticated;

CREATE FUNCTION turfscore_deletion.guard_archived_match()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  old_match_id uuid;
  new_match_id uuid;
BEGIN
  IF TG_TABLE_NAME = 'matches' THEN
    IF TG_OP <> 'INSERT' THEN old_match_id := OLD.id; END IF;
    IF TG_OP <> 'DELETE' THEN new_match_id := NEW.id; END IF;
  ELSE
    IF TG_OP <> 'INSERT' THEN old_match_id := OLD.match_id; END IF;
    IF TG_OP <> 'DELETE' THEN new_match_id := NEW.match_id; END IF;
  END IF;

  IF EXISTS (
    SELECT FROM turfscore_deletion.archived_matches
    WHERE match_id IN (old_match_id, new_match_id)
  ) THEN
    RAISE EXCEPTION 'Archived scorecards are read-only' USING ERRCODE = '55000';
  END IF;

  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION turfscore_deletion.guard_archived_match() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER guard_archived_scorecard
BEFORE INSERT OR UPDATE OR DELETE ON public.matches
FOR EACH ROW EXECUTE FUNCTION turfscore_deletion.guard_archived_match();

CREATE TRIGGER guard_archived_scorecard
BEFORE INSERT OR UPDATE OR DELETE ON public.innings
FOR EACH ROW EXECUTE FUNCTION turfscore_deletion.guard_archived_match();

CREATE TRIGGER guard_archived_scorecard
BEFORE INSERT OR UPDATE OR DELETE ON public.match_players
FOR EACH ROW EXECUTE FUNCTION turfscore_deletion.guard_archived_match();

CREATE TRIGGER guard_archived_scorecard
BEFORE INSERT OR UPDATE OR DELETE ON public.deliveries
FOR EACH ROW EXECUTE FUNCTION turfscore_deletion.guard_archived_match();

COMMIT;
