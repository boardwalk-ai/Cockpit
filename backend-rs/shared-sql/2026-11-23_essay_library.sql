-- Essay Library: one shelf for every essay from Essays (GhostWriter), Guided
-- Generation and Doc Oct, with a lease lock so one essay is edited in one
-- place at a time.
--
-- Additive only: existing rows keep their data. Rows already in `documents`
-- came from Doc Oct (app and web), so they default to mode 'dococt'.
-- Locks live in their own table: `documents` has an updated_at trigger, and a
-- heartbeat must not move an essay to the top of the shelf.

BEGIN;

ALTER TABLE documents
    ADD COLUMN IF NOT EXISTS mode   text NOT NULL DEFAULT 'dococt',  -- essays | guided | dococt
    ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'finished', -- in_progress | finished
    ADD COLUMN IF NOT EXISTS step   text NOT NULL DEFAULT '';         -- e.g. 'Step 5 of 9 · Generation'

CREATE TABLE IF NOT EXISTS document_locks (
    document_id uuid PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
    user_id     uuid NOT NULL,
    holder      text NOT NULL,                 -- one app session, or a server worker
    mode        text NOT NULL,                 -- which tool holds it
    device      text NOT NULL DEFAULT '',      -- shown on the other devices
    kind        text NOT NULL DEFAULT 'editor',-- editor | worker (workers can't be taken over)
    expires_at  timestamptz NOT NULL,          -- a lease: renewed by heartbeats, freed when it lapses
    acquired_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_document_locks_user ON document_locks (user_id);

COMMIT;
