-- lensDM schema.
--
-- This script is idempotent and runs on every boot. It is sent as a single
-- simple-protocol query, so Postgres executes it as one implicit transaction:
-- either every statement applies or none do. The advisory lock serialises
-- concurrent boots (e.g. during a rolling deploy).
SELECT pg_advisory_xact_lock(727115001);

CREATE EXTENSION IF NOT EXISTS vector;

-- ---------------------------------------------------------------------------
-- Users
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS users (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    username     TEXT NOT NULL UNIQUE,
    display_name TEXT NOT NULL DEFAULT '',
    created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT users_username_format CHECK (username ~ '^[a-z0-9_.]{3,30}$')
);

-- ---------------------------------------------------------------------------
-- Posts (media lives in R2; only object keys are stored here)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS posts (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id           UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    caption           TEXT NOT NULL DEFAULT '',
    image_r2_key      TEXT,
    audio_r2_key      TEXT,
    content_embedding vector(3),
    like_count        BIGINT NOT NULL DEFAULT 0 CHECK (like_count >= 0),
    view_count        BIGINT NOT NULL DEFAULT 0 CHECK (view_count >= 0),
    created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT posts_has_media CHECK (image_r2_key IS NOT NULL OR audio_r2_key IS NOT NULL)
);

-- Approximate nearest-neighbour search for the personalised feed (`<=>`).
CREATE INDEX IF NOT EXISTS posts_content_embedding_hnsw_idx
    ON posts USING hnsw (content_embedding vector_cosine_ops);
-- Trending candidate scan ("most recent N posts").
CREATE INDEX IF NOT EXISTS posts_created_at_idx ON posts (created_at DESC);
-- Supports ON DELETE CASCADE from users and per-user profile grids.
CREATE INDEX IF NOT EXISTS posts_user_id_created_at_idx ON posts (user_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- User taste profile
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS user_preferences (
    user_id              UUID PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
    preference_embedding vector(3) NOT NULL,
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------------------------------------------------------------------------
-- Chat
-- ---------------------------------------------------------------------------
-- One room per unordered pair of users. The room id is a deterministic UUIDv5
-- of the sorted pair, so the server can route and persist messages without a
-- database lookup on the hot path.
CREATE TABLE IF NOT EXISTS chat_rooms (
    id         UUID PRIMARY KEY,
    user_a     UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    user_b     UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chat_rooms_ordered_pair CHECK (user_a < user_b),
    CONSTRAINT chat_rooms_pair_key UNIQUE (user_a, user_b)
);
CREATE INDEX IF NOT EXISTS chat_rooms_user_b_idx ON chat_rooms (user_b);

CREATE TABLE IF NOT EXISTS chat_messages (
    id         UUID PRIMARY KEY,
    room_id    UUID NOT NULL REFERENCES chat_rooms (id) ON DELETE CASCADE,
    sender_id  UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    msg_type   TEXT NOT NULL CHECK (msg_type IN ('text', 'image')),
    body       TEXT NOT NULL DEFAULT '',
    media_key  TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chat_messages_image_has_media CHECK (msg_type <> 'image' OR media_key IS NOT NULL)
);

-- Cursor pagination for history: WHERE room_id = $1 AND (created_at, id) < (...)
-- ORDER BY created_at DESC, id DESC. `id` is the tie-breaker for equal timestamps.
CREATE INDEX IF NOT EXISTS chat_messages_room_created_idx
    ON chat_messages (room_id, created_at DESC, id DESC);
-- Tiny block-range index for the 30-day retention DELETE (rows arrive in time order).
CREATE INDEX IF NOT EXISTS chat_messages_created_at_brin_idx
    ON chat_messages USING brin (created_at);

-- ---------------------------------------------------------------------------
-- Astrology matching
-- ---------------------------------------------------------------------------
-- Raw birth details are the source of truth; the JSONB charts are a cache
-- recomputed whenever chart_versions differs from what the binary computes.
CREATE TABLE IF NOT EXISTS birth_profiles (
    user_id         UUID PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
    full_name       TEXT NOT NULL,
    gender          TEXT NOT NULL CHECK (gender IN ('female', 'male', 'other')),
    birth_date      DATE NOT NULL,
    birth_time      TIME NOT NULL,
    timezone        TEXT NOT NULL,
    utc_offset_hint TEXT NOT NULL DEFAULT '',
    latitude        DOUBLE PRECISION NOT NULL CHECK (latitude BETWEEN -90 AND 90),
    longitude       DOUBLE PRECISION NOT NULL CHECK (longitude BETWEEN -180 AND 180),
    birth_utc       TIMESTAMPTZ NOT NULL,
    birth_resolved  JSONB NOT NULL,
    vakya_chart     JSONB NOT NULL,
    thiru_chart     JSONB NOT NULL,
    western_chart   JSONB NOT NULL,
    numerology      JSONB NOT NULL,
    chart_versions  JSONB NOT NULL,
    -- Filter columns, denormalised from the charts for indexed search.
    vakya_nakshatra SMALLINT NOT NULL,
    thiru_nakshatra SMALLINT NOT NULL,
    vakya_dosha     BOOLEAN NOT NULL,
    thiru_dosha     BOOLEAN NOT NULL,
    western_sun     SMALLINT NOT NULL,
    life_path       SMALLINT NOT NULL,
    computed_at     TIMESTAMPTZ NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS birth_profiles_vakya_nakshatra_idx ON birth_profiles (vakya_nakshatra);
CREATE INDEX IF NOT EXISTS birth_profiles_thiru_nakshatra_idx ON birth_profiles (thiru_nakshatra);
CREATE INDEX IF NOT EXISTS birth_profiles_vakya_dosha_idx ON birth_profiles (vakya_dosha);
CREATE INDEX IF NOT EXISTS birth_profiles_thiru_dosha_idx ON birth_profiles (thiru_dosha);
CREATE INDEX IF NOT EXISTS birth_profiles_western_sun_idx ON birth_profiles (western_sun);
CREATE INDEX IF NOT EXISTS birth_profiles_life_path_idx ON birth_profiles (life_path);

CREATE TABLE IF NOT EXISTS match_preferences (
    user_id           UUID PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
    preferred_engines TEXT[] NOT NULL DEFAULT '{}',
    dealbreakers      JSONB NOT NULL DEFAULT '{}',
    numerology_system TEXT NOT NULL DEFAULT 'PYTHAGOREAN'
                      CHECK (numerology_system IN ('PYTHAGOREAN', 'CHALDEAN')),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Every evaluated report, keyed so a repeat view with unchanged inputs and
-- engine versions is served from here (and remains auditable).
CREATE TABLE IF NOT EXISTS match_requests (
    id                   UUID PRIMARY KEY,
    requester_id         UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    target_id            UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    engine_versions_hash TEXT NOT NULL,
    report               JSONB NOT NULL,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT match_requests_key UNIQUE (requester_id, target_id, engine_versions_hash)
);
CREATE INDEX IF NOT EXISTS match_requests_target_idx ON match_requests (target_id);
