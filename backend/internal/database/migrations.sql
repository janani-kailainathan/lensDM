-- mydm schema.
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
