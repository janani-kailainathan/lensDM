-- Compatibility takes under a millisecond to work out, and one row per pair of
-- people would fill the database.
DROP TABLE match_reports;

-- No text with an interest request: people talk only after they match.
ALTER TABLE interests DROP COLUMN note;

-- Who ended a match. The other person cannot ask again for a while.
ALTER TABLE matches ADD COLUMN ended_by_profile_id UUID REFERENCES profiles (id) ON DELETE SET NULL;

-- Reporting the same thing twice counts once.
CREATE UNIQUE INDEX reports_open_key ON reports
    (reporter_account_id, profile_id, COALESCE(post_id, '00000000-0000-0000-0000-000000000000'))
    WHERE status = 'open';

-- As before, and whoever sent you an interest request is visible to you while
-- it waits, whatever their settings.
CREATE OR REPLACE FUNCTION profile_visible(viewer UUID, target UUID) RETURNS BOOLEAN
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
          AND (mt.matched OR st.visible_to = 'everyone' OR (st.visible_to = 'verified' AND vp.verified_at IS NOT NULL)
               OR EXISTS (SELECT 1 FROM interests i
                   WHERE i.from_profile_id = p.id AND i.to_profile_id = v.id AND i.status = 'pending'))
          AND NOT EXISTS (SELECT 1 FROM blocks b
              WHERE (b.blocker_profile_id = p.id AND b.blocked_profile_id = v.id)
                 OR (b.blocker_profile_id = v.id AND b.blocked_profile_id = p.id)))
$$;

-- Whether viewer may see target's charts, which reveal the time of birth.
CREATE FUNCTION horoscope_visible(viewer UUID, target UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE AS $$
    SELECT profile_visible(viewer, target) AND (
        viewer = target
        OR EXISTS (SELECT 1 FROM matches m WHERE m.ended_at IS NULL
            AND m.profile_a_id = LEAST(viewer, target) AND m.profile_b_id = GREATEST(viewer, target))
        OR EXISTS (SELECT 1 FROM birth_details b, profiles v JOIN people vp ON vp.id = v.person_id
            WHERE b.profile_id = target AND b.visible_to = 'verified' AND v.id = viewer AND vp.verified_at IS NOT NULL))
$$;
