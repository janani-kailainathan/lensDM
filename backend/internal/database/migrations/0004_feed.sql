-- A like can be one of five reactions.
ALTER TABLE likes ADD COLUMN reaction TEXT NOT NULL DEFAULT 'love'
    CHECK (reaction IN ('love', 'haha', 'wow', 'clap', 'aww'));

CREATE TABLE follows (
    follower_profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    followed_profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (follower_profile_id, followed_profile_id),
    CONSTRAINT follows_not_self CHECK (follower_profile_id <> followed_profile_id)
);
CREATE INDEX follows_followed_idx ON follows (followed_profile_id);

-- The one rule for who can see whom. Profiles, posts and the feed all use it.
CREATE FUNCTION profile_visible(viewer UUID, target UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE AS $$
    SELECT viewer = target OR EXISTS (
        SELECT 1
        FROM profiles p
        JOIN settings st ON st.profile_id = p.id
        JOIN profile_members me ON me.profile_id = p.id AND me.role = 'self'
        JOIN accounts a ON a.id = me.account_id
        JOIN profiles v ON v.id = viewer
        JOIN people vp ON vp.id = v.person_id
        CROSS JOIN LATERAL (SELECT EXISTS (
            SELECT 1 FROM matches m WHERE m.ended_at IS NULL
            AND m.profile_a_id = LEAST(p.id, v.id) AND m.profile_b_id = GREATEST(p.id, v.id)) AS matched) mt
        WHERE p.id = target
          AND a.status = 'active'
          AND (p.status = 'active' OR (p.status = 'paused' AND mt.matched))
          AND (mt.matched OR st.visible_to = 'everyone' OR (st.visible_to = 'verified' AND vp.verified_at IS NOT NULL))
          AND NOT EXISTS (SELECT 1 FROM blocks b
              WHERE (b.blocker_profile_id = p.id AND b.blocked_profile_id = v.id)
                 OR (b.blocker_profile_id = v.id AND b.blocked_profile_id = p.id)))
$$;
