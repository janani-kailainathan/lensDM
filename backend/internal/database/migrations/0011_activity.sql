-- Followers and reactions after this moment are new to the person.
ALTER TABLE profiles ADD COLUMN activity_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW();
