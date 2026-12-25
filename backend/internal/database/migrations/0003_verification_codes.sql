-- The code someone must say in their selfie video. It shows the video is new.
CREATE TABLE verification_codes (
    person_id  UUID PRIMARY KEY REFERENCES people (id) ON DELETE CASCADE,
    code       TEXT NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL
);
