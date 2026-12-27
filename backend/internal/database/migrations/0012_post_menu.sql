-- Posts a person keeps, and people whose posts they don't want in the feed. Both are
-- private to that person.
CREATE TABLE saved_posts (
    post_id    UUID NOT NULL REFERENCES posts (id) ON DELETE CASCADE,
    profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (post_id, profile_id)
);
CREATE INDEX saved_posts_profile_idx ON saved_posts (profile_id, created_at DESC);

CREATE TABLE muted_profiles (
    profile_id       UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    muted_profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (profile_id, muted_profile_id),
    CONSTRAINT muted_profiles_not_self CHECK (profile_id <> muted_profile_id)
);
CREATE INDEX muted_profiles_muted_idx ON muted_profiles (muted_profile_id);
