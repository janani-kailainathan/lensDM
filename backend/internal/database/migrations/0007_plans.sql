-- Everyone starts with a free month. plan_until is the end of the free month or
-- of the paid time, whichever is later. The triggers below keep it right, so
-- every check is a comparison with one column.
DROP TABLE trials;
ALTER TABLE accounts
    ADD COLUMN trial_ends_at TIMESTAMPTZ NOT NULL DEFAULT NOW() + INTERVAL '1 month',
    ADD COLUMN plan_until    TIMESTAMPTZ NOT NULL DEFAULT NOW() + INTERVAL '1 month';

-- Whether a plan is running follows from the dates, so it can never be stale.
ALTER TABLE subscriptions
    DROP COLUMN status,
    ADD COLUMN transaction_id TEXT NOT NULL,             -- the latest payment
    ADD COLUMN grace_until    TIMESTAMPTZ,               -- the payment failed; the provider still tries
    ADD COLUMN refunded_at    TIMESTAMPTZ,
    ADD COLUMN renews         BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN sandbox        BOOLEAN NOT NULL DEFAULT FALSE, -- a test purchase, no real money
    ADD COLUMN signed_at      TIMESTAMPTZ NOT NULL;      -- of the provider's data, to ignore old news

CREATE FUNCTION set_plan_until() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    NEW.plan_until := GREATEST(NEW.trial_ends_at, (
        SELECT max(GREATEST(expires_at, grace_until)) FROM subscriptions
        WHERE account_id = NEW.id AND refunded_at IS NULL));
    RETURN NEW;
END
$$;
CREATE TRIGGER accounts_plan_until BEFORE INSERT OR UPDATE OF trial_ends_at ON accounts
    FOR EACH ROW EXECUTE FUNCTION set_plan_until();

CREATE FUNCTION subscription_changed() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    UPDATE accounts SET trial_ends_at = trial_ends_at WHERE id = NEW.account_id; -- runs set_plan_until
    RETURN NULL;
END
$$;
CREATE TRIGGER subscriptions_plan_until AFTER INSERT OR UPDATE ON subscriptions
    FOR EACH ROW EXECUTE FUNCTION subscription_changed();

-- Logins and ID documents that had their free month, as keyed hashes. They stay
-- for a year after an account is deleted, so that deleting does not give another.
CREATE TABLE used_trials (
    type          TEXT NOT NULL,
    value_hash    BYTEA NOT NULL,
    trial_ends_at TIMESTAMPTZ NOT NULL,
    PRIMARY KEY (type, value_hash)
);

-- Records that an account uses this login or document. If it had its free month
-- before, the account's free month ends when that one did.
CREATE FUNCTION use_trial(account UUID, kind TEXT, hash BYTEA) RETURNS VOID LANGUAGE sql AS $$
    WITH used AS (
        INSERT INTO used_trials AS u (type, value_hash, trial_ends_at)
        SELECT kind, hash, a.trial_ends_at FROM accounts a WHERE a.id = account
        ON CONFLICT (type, value_hash) DO UPDATE SET trial_ends_at = LEAST(u.trial_ends_at, EXCLUDED.trial_ends_at)
        RETURNING u.trial_ends_at)
    UPDATE accounts a SET trial_ends_at = used.trial_ends_at FROM used WHERE a.id = account AND used.trial_ends_at < a.trial_ends_at
$$;

-- As before, and without a plan only your matches see you, like when paused.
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
          AND ((p.status = 'active' AND a.plan_until > NOW()) OR (p.status IN ('active', 'paused') AND mt.matched))
          AND (mt.matched OR st.visible_to = 'everyone' OR (st.visible_to = 'verified' AND vp.verified_at IS NOT NULL)
               OR EXISTS (SELECT 1 FROM interests i
                   WHERE i.from_profile_id = p.id AND i.to_profile_id = v.id AND i.status = 'pending'))
          AND NOT EXISTS (SELECT 1 FROM blocks b
              WHERE (b.blocker_profile_id = p.id AND b.blocked_profile_id = v.id)
                 OR (b.blocker_profile_id = v.id AND b.blocked_profile_id = p.id)))
$$;
