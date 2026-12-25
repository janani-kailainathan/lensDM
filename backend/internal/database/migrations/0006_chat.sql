-- A heart from the person who received the message.
ALTER TABLE messages ADD COLUMN liked_at TIMESTAMPTZ;

-- Finds what someone sent in the last minute.
DROP INDEX messages_sender_idx;
CREATE INDEX messages_sender_idx ON messages (sender_profile_id, created_at DESC);

-- Apple needs to know which app and which of its two servers a token is for.
ALTER TABLE devices ADD COLUMN app_id TEXT NOT NULL, ADD COLUMN sandbox BOOLEAN NOT NULL;

-- A person can be reported once for each post and each message.
DROP INDEX reports_open_key;
CREATE UNIQUE INDEX reports_open_key ON reports
    (reporter_account_id, profile_id, COALESCE(post_id, message_id, '00000000-0000-0000-0000-000000000000'))
    WHERE status = 'open';

-- Unread messages for one of the two people. Counting stops at 100.
CREATE FUNCTION unread_messages(conversation UUID, reader UUID) RETURNS BIGINT
LANGUAGE sql STABLE AS $$
    SELECT count(*) FROM (
        SELECT 1 FROM messages m
        WHERE m.conversation_id = conversation AND m.sender_profile_id <> reader
          AND m.created_at > COALESCE((SELECT r.read_at FROM read_markers r
              WHERE r.conversation_id = conversation AND r.profile_id = reader), '-infinity')
        LIMIT 100) unread
$$;

-- When one person deletes their account, the messages of both go. This hands the
-- photos of the other person to the clean-up too.
CREATE FUNCTION release_chat_photo() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE uploads SET attached_at = NULL, created_at = LEAST(created_at, NOW() - INTERVAL '1 day')
    WHERE bucket = 'chat' AND object_key = OLD.object_key;
    RETURN NULL;
END
$$;
CREATE TRIGGER messages_release_photo AFTER DELETE ON messages
    FOR EACH ROW WHEN (OLD.object_key IS NOT NULL) EXECUTE FUNCTION release_chat_photo();
