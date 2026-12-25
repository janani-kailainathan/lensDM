-- lensDM schema. Design: IDENTITY.md and ARCHITECTURE.md.
-- Applied once, inside a transaction. Never edit this file after it has run in
-- production: add a new numbered file instead.

-- ---------------------------------------------------------------------------
-- Identity
-- ---------------------------------------------------------------------------
-- A real human. Name and date of birth are copied from the approved document.
CREATE TABLE people (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    legal_name    TEXT,
    date_of_birth DATE,
    verified_at   TIMESTAMPTZ,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT people_verified_has_details
        CHECK (verified_at IS NULL OR (legal_name IS NOT NULL AND date_of_birth IS NOT NULL))
);

-- number_hash is an HMAC keyed outside the database, never the number itself.
CREATE TABLE identity_docs (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    person_id   UUID NOT NULL REFERENCES people (id) ON DELETE CASCADE,
    type        TEXT NOT NULL CHECK (type IN ('ic', 'passport')),
    country     TEXT NOT NULL CHECK (country ~ '^[A-Z]{2}$'),
    number_hash BYTEA NOT NULL,
    status      TEXT NOT NULL DEFAULT 'pending'
                CHECK (status IN ('pending', 'approved', 'rejected', 'revoked')),
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    decided_at  TIMESTAMPTZ
);
-- One approved document belongs to exactly one person.
CREATE UNIQUE INDEX identity_docs_approved_key
    ON identity_docs (type, country, number_hash) WHERE status = 'approved';
CREATE INDEX identity_docs_person_idx ON identity_docs (person_id);

CREATE TABLE accounts (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    person_id  UUID NOT NULL UNIQUE REFERENCES people (id) ON DELETE CASCADE,
    status     TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'suspended', 'banned')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- value is Apple's or Google's permanent user ID. Email is for contact only.
CREATE TABLE login_methods (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id              UUID NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    type                    TEXT NOT NULL CHECK (type IN ('apple', 'google')),
    value                   TEXT NOT NULL,
    email                   TEXT,
    encrypted_refresh_token BYTEA, -- Apple: needed to revoke access on deletion
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT login_methods_key UNIQUE (type, value)
);
CREATE INDEX login_methods_account_idx ON login_methods (account_id);

CREATE TABLE sessions (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id   UUID NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    token_hash   BYTEA NOT NULL UNIQUE,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_used_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expires_at   TIMESTAMPTZ NOT NULL
);
CREATE INDEX sessions_account_idx ON sessions (account_id);
CREATE INDEX sessions_expires_idx ON sessions (expires_at);

-- Ending a session also removes its push token.
CREATE TABLE devices (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id UUID NOT NULL UNIQUE REFERENCES sessions (id) ON DELETE CASCADE,
    platform   TEXT NOT NULL CHECK (platform IN ('ios', 'android')),
    push_token TEXT NOT NULL UNIQUE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Identifiers of banned people. Kept after account deletion.
CREATE TABLE banned_identifiers (
    type       TEXT NOT NULL CHECK (type IN ('ic', 'passport', 'apple', 'google')),
    value_hash BYTEA NOT NULL,
    reason     TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (type, value_hash)
);

-- ---------------------------------------------------------------------------
-- Verification
-- ---------------------------------------------------------------------------
CREATE TABLE verification_requests (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    person_id          UUID NOT NULL REFERENCES people (id) ON DELETE CASCADE,
    identity_doc_id    UUID NOT NULL REFERENCES identity_docs (id) ON DELETE CASCADE,
    status             TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
    spoken_code        TEXT NOT NULL, -- the user says this in the selfie video
    document_front_key TEXT NOT NULL,
    document_back_key  TEXT,
    selfie_video_key   TEXT NOT NULL,
    decision_reason    TEXT,
    reviewed_by        TEXT,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    reviewed_at        TIMESTAMPTZ,
    files_deleted_at   TIMESTAMPTZ
);
CREATE UNIQUE INDEX verification_requests_pending_key
    ON verification_requests (person_id) WHERE status = 'pending';
CREATE INDEX verification_requests_queue_idx ON verification_requests (status, created_at);
CREATE INDEX verification_requests_doc_idx ON verification_requests (identity_doc_id);

-- Every time a reviewer opens an ID photo or selfie video.
CREATE TABLE verification_views (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    request_id UUID NOT NULL REFERENCES verification_requests (id) ON DELETE CASCADE,
    viewer     TEXT NOT NULL,
    object_key TEXT NOT NULL,
    viewed_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX verification_views_request_idx ON verification_views (request_id);

-- ---------------------------------------------------------------------------
-- Profiles
-- ---------------------------------------------------------------------------
CREATE TABLE profiles (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    person_id    UUID NOT NULL UNIQUE REFERENCES people (id) ON DELETE CASCADE,
    handle       TEXT NOT NULL UNIQUE CHECK (handle ~ '^[a-z0-9_.]{3,30}$'),
    display_name TEXT NOT NULL,
    status       TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'paused', 'hidden')),
    created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Who may act for a profile. Only 'self' until the broker app exists.
CREATE TABLE profile_members (
    account_id UUID NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    role       TEXT NOT NULL CHECK (role IN ('self')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (account_id, profile_id)
);
CREATE UNIQUE INDEX profile_members_one_self_per_account ON profile_members (account_id) WHERE role = 'self';
CREATE UNIQUE INDEX profile_members_one_self_per_profile ON profile_members (profile_id) WHERE role = 'self';

CREATE TABLE profile_details (
    profile_id    UUID PRIMARY KEY REFERENCES profiles (id) ON DELETE CASCADE,
    gender        TEXT NOT NULL CHECK (gender IN ('female', 'male')),
    height_cm     SMALLINT CHECK (height_cm BETWEEN 100 AND 250),
    community     TEXT NOT NULL DEFAULT '',
    mother_tongue TEXT NOT NULL DEFAULT '',
    education     TEXT NOT NULL DEFAULT '',
    job           TEXT NOT NULL DEFAULT '',
    city          TEXT NOT NULL DEFAULT '',
    bio           TEXT NOT NULL DEFAULT '',
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE profile_photos (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    object_key TEXT NOT NULL UNIQUE,
    position   SMALLINT NOT NULL CHECK (position >= 0), -- 0 is the main photo
    status     TEXT NOT NULL DEFAULT 'approved' CHECK (status IN ('pending', 'approved', 'rejected')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
-- A new main photo can wait for review while the approved one still shows.
CREATE UNIQUE INDEX profile_photos_position_key
    ON profile_photos (profile_id, position) WHERE status = 'approved';
CREATE INDEX profile_photos_profile_idx ON profile_photos (profile_id);

CREATE TABLE partner_preferences (
    profile_id        UUID PRIMARY KEY REFERENCES profiles (id) ON DELETE CASCADE,
    seeking           TEXT NOT NULL CHECK (seeking IN ('bride', 'groom')),
    min_age           SMALLINT NOT NULL DEFAULT 18 CHECK (min_age >= 18),
    max_age           SMALLINT NOT NULL DEFAULT 99,
    communities       TEXT[] NOT NULL DEFAULT '{}', -- empty = any
    preferred_engines TEXT[] NOT NULL DEFAULT '{}', -- empty = every engine
    dealbreakers      JSONB NOT NULL DEFAULT '{}',
    numerology_system TEXT NOT NULL DEFAULT 'PYTHAGOREAN'
                      CHECK (numerology_system IN ('PYTHAGOREAN', 'CHALDEAN')),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT partner_preferences_age_range CHECK (max_age >= min_age)
);

CREATE TABLE settings (
    profile_id       UUID PRIMARY KEY REFERENCES profiles (id) ON DELETE CASCADE,
    language         TEXT NOT NULL DEFAULT 'en' CHECK (language IN ('en', 'si', 'ta')),
    visible_to       TEXT NOT NULL DEFAULT 'everyone' CHECK (visible_to IN ('everyone', 'verified', 'matches')),
    notify_interests BOOLEAN NOT NULL DEFAULT TRUE,
    notify_messages  BOOLEAN NOT NULL DEFAULT TRUE,
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- Horoscope
-- ---------------------------------------------------------------------------
-- The source of truth. charts is a cache computed from it.
CREATE TABLE birth_details (
    profile_id      UUID PRIMARY KEY REFERENCES profiles (id) ON DELETE CASCADE,
    name_at_birth   TEXT NOT NULL,
    birth_date      DATE NOT NULL,
    birth_time      TIME NOT NULL,
    birth_place     TEXT NOT NULL DEFAULT '',
    timezone        TEXT NOT NULL,
    utc_offset_hint TEXT NOT NULL DEFAULT '',
    latitude        DOUBLE PRECISION NOT NULL CHECK (latitude BETWEEN -90 AND 90),
    longitude       DOUBLE PRECISION NOT NULL CHECK (longitude BETWEEN -180 AND 180),
    visible_to      TEXT NOT NULL DEFAULT 'matches' CHECK (visible_to IN ('matches', 'verified')),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE charts (
    profile_id      UUID PRIMARY KEY REFERENCES birth_details (profile_id) ON DELETE CASCADE,
    birth_resolved  JSONB NOT NULL,
    vakya           JSONB NOT NULL,
    thirukanitham   JSONB NOT NULL,
    western         JSONB NOT NULL,
    numerology      JSONB NOT NULL,
    versions        JSONB NOT NULL, -- recomputed when these fall behind the code
    vakya_nakshatra SMALLINT NOT NULL,
    thiru_nakshatra SMALLINT NOT NULL,
    vakya_dosha     BOOLEAN NOT NULL,
    thiru_dosha     BOOLEAN NOT NULL,
    computed_at     TIMESTAMPTZ NOT NULL
);

CREATE TABLE match_reports (
    id                   UUID PRIMARY KEY,
    requester_profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    target_profile_id    UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    engine_versions_hash TEXT NOT NULL,
    report               JSONB NOT NULL,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT match_reports_key UNIQUE (requester_profile_id, target_profile_id, engine_versions_hash)
);
CREATE INDEX match_reports_target_idx ON match_reports (target_profile_id);

-- ---------------------------------------------------------------------------
-- Posts
-- ---------------------------------------------------------------------------
CREATE TABLE posts (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    caption    TEXT NOT NULL DEFAULT '',
    audio_key  TEXT,
    hidden_at  TIMESTAMPTZ, -- hidden by a moderator
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX posts_feed_idx ON posts (created_at DESC, id DESC) WHERE hidden_at IS NULL;
CREATE INDEX posts_profile_idx ON posts (profile_id, created_at DESC);

CREATE TABLE post_media (
    post_id    UUID NOT NULL REFERENCES posts (id) ON DELETE CASCADE,
    position   SMALLINT NOT NULL CHECK (position >= 0),
    object_key TEXT NOT NULL UNIQUE,
    width      INTEGER NOT NULL CHECK (width > 0),
    height     INTEGER NOT NULL CHECK (height > 0),
    PRIMARY KEY (post_id, position)
);

CREATE TABLE likes (
    post_id    UUID NOT NULL REFERENCES posts (id) ON DELETE CASCADE,
    profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (post_id, profile_id)
);
CREATE INDEX likes_profile_idx ON likes (profile_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- Matching
-- ---------------------------------------------------------------------------
CREATE TABLE interests (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    from_profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    to_profile_id   UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    status          TEXT NOT NULL DEFAULT 'pending'
                    CHECK (status IN ('pending', 'accepted', 'declined', 'withdrawn')),
    note            TEXT NOT NULL DEFAULT '',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    responded_at    TIMESTAMPTZ,
    CONSTRAINT interests_not_self CHECK (from_profile_id <> to_profile_id)
);
-- One open request per pair, whichever side sent it.
CREATE UNIQUE INDEX interests_pending_pair_key
    ON interests (LEAST(from_profile_id, to_profile_id), GREATEST(from_profile_id, to_profile_id))
    WHERE status = 'pending';
CREATE INDEX interests_to_idx ON interests (to_profile_id, created_at DESC);
CREATE INDEX interests_from_idx ON interests (from_profile_id, created_at DESC);

CREATE TABLE matches (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    profile_a_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    profile_b_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    interest_id  UUID NOT NULL UNIQUE REFERENCES interests (id) ON DELETE CASCADE,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ended_at     TIMESTAMPTZ,
    end_reason   TEXT CHECK (end_reason IN ('unmatch', 'block', 'ban')),
    CONSTRAINT matches_ordered_pair CHECK (profile_a_id < profile_b_id),
    CONSTRAINT matches_end_has_reason CHECK ((ended_at IS NULL) = (end_reason IS NULL))
);
CREATE UNIQUE INDEX matches_active_pair_key ON matches (profile_a_id, profile_b_id) WHERE ended_at IS NULL;
CREATE INDEX matches_b_idx ON matches (profile_b_id);

CREATE TABLE blocks (
    blocker_profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    blocked_profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (blocker_profile_id, blocked_profile_id),
    CONSTRAINT blocks_not_self CHECK (blocker_profile_id <> blocked_profile_id)
);
CREATE INDEX blocks_blocked_idx ON blocks (blocked_profile_id);

-- ---------------------------------------------------------------------------
-- Chat
-- ---------------------------------------------------------------------------
CREATE TABLE conversations (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    match_id   UUID NOT NULL UNIQUE REFERENCES matches (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE messages (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    conversation_id   UUID NOT NULL REFERENCES conversations (id) ON DELETE CASCADE,
    sender_profile_id UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    client_id         UUID NOT NULL, -- chosen by the app, so a retry is not a duplicate
    type              TEXT NOT NULL CHECK (type IN ('text', 'photo')),
    body              TEXT NOT NULL DEFAULT '',
    object_key        TEXT,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at        TIMESTAMPTZ,
    CONSTRAINT messages_client_key UNIQUE (conversation_id, sender_profile_id, client_id),
    CONSTRAINT messages_photo_has_object CHECK (type <> 'photo' OR object_key IS NOT NULL OR deleted_at IS NOT NULL)
);
CREATE INDEX messages_history_idx ON messages (conversation_id, created_at DESC, id DESC);
CREATE INDEX messages_sender_idx ON messages (sender_profile_id);

CREATE TABLE read_markers (
    conversation_id UUID NOT NULL REFERENCES conversations (id) ON DELETE CASCADE,
    profile_id      UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    read_at         TIMESTAMPTZ NOT NULL,
    PRIMARY KEY (conversation_id, profile_id)
);
CREATE INDEX read_markers_profile_idx ON read_markers (profile_id);

-- ---------------------------------------------------------------------------
-- Payments
-- ---------------------------------------------------------------------------
CREATE TABLE trials (
    account_id UUID PRIMARY KEY REFERENCES accounts (id) ON DELETE CASCADE,
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expires_at TIMESTAMPTZ NOT NULL
);

CREATE TABLE subscriptions (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id  UUID NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    plan        TEXT NOT NULL CHECK (plan IN ('basic', 'plus')), -- plus adds AI
    source      TEXT NOT NULL CHECK (source IN ('apple', 'website')),
    external_id TEXT NOT NULL, -- the provider's own subscription ID
    status      TEXT NOT NULL CHECK (status IN ('active', 'grace', 'expired', 'refunded')),
    expires_at  TIMESTAMPTZ NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT subscriptions_external_key UNIQUE (source, external_id)
);
CREATE INDEX subscriptions_account_idx ON subscriptions (account_id, expires_at DESC);

-- Raw provider notifications. The unique key makes processing happen once.
CREATE TABLE payment_events (
    id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    source       TEXT NOT NULL CHECK (source IN ('apple', 'website')),
    event_id     TEXT NOT NULL,
    payload      JSONB NOT NULL,
    received_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    processed_at TIMESTAMPTZ,
    CONSTRAINT payment_events_key UNIQUE (source, event_id)
);

-- ---------------------------------------------------------------------------
-- Safety
-- ---------------------------------------------------------------------------
-- reporter_email is for reports from the website, without an account.
CREATE TABLE reports (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_account_id UUID REFERENCES accounts (id) ON DELETE SET NULL,
    reporter_email      TEXT,
    profile_id          UUID NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
    post_id             UUID REFERENCES posts (id) ON DELETE SET NULL,
    message_id          UUID REFERENCES messages (id) ON DELETE SET NULL,
    reason              TEXT NOT NULL CHECK (reason IN ('impersonation', 'inappropriate', 'harassment', 'scam', 'underage', 'other')),
    details             TEXT NOT NULL DEFAULT '',
    status              TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'actioned', 'dismissed')),
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    resolved_at         TIMESTAMPTZ
);
CREATE INDEX reports_queue_idx ON reports (status, created_at);
CREATE INDEX reports_profile_idx ON reports (profile_id);

-- "My document is already used by someone else."
CREATE TABLE disputes (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    person_id       UUID NOT NULL REFERENCES people (id) ON DELETE CASCADE,
    identity_doc_id UUID NOT NULL REFERENCES identity_docs (id) ON DELETE CASCADE, -- the existing approved document
    status          TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'upheld', 'rejected')),
    details         TEXT NOT NULL DEFAULT '',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    resolved_at     TIMESTAMPTZ
);
CREATE INDEX disputes_queue_idx ON disputes (status, created_at);

-- No foreign key on the target: the record must outlive what it describes.
CREATE TABLE admin_actions (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    admin       TEXT NOT NULL,
    action      TEXT NOT NULL,
    target_type TEXT NOT NULL,
    target_id   TEXT NOT NULL,
    details     JSONB NOT NULL DEFAULT '{}',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX admin_actions_target_idx ON admin_actions (target_type, target_id);

-- ---------------------------------------------------------------------------
-- System
-- ---------------------------------------------------------------------------
-- account_id becomes null on deletion, so the file can still be cleaned up.
CREATE TABLE uploads (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id   UUID REFERENCES accounts (id) ON DELETE SET NULL,
    bucket       TEXT NOT NULL CHECK (bucket IN ('media', 'chat', 'verification')),
    object_key   TEXT NOT NULL,
    content_type TEXT NOT NULL,
    size_bytes   BIGINT NOT NULL CHECK (size_bytes > 0),
    attached_at  TIMESTAMPTZ,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uploads_object_key UNIQUE (bucket, object_key)
);
CREATE INDEX uploads_unattached_idx ON uploads (created_at) WHERE attached_at IS NULL;
CREATE INDEX uploads_account_idx ON uploads (account_id);

CREATE TABLE jobs (
    id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    kind         TEXT NOT NULL,
    payload      JSONB NOT NULL DEFAULT '{}',
    run_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    attempts     INTEGER NOT NULL DEFAULT 0,
    locked_until TIMESTAMPTZ,
    last_error   TEXT,
    finished_at  TIMESTAMPTZ,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX jobs_ready_idx ON jobs (run_at) WHERE finished_at IS NULL;
