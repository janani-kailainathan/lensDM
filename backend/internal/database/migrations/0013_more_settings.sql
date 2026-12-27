-- Who may ask me to match, whether matches see when I was active, words I don't want in
-- my feed, and notifications without sound at night, in the phone's time zone.
ALTER TABLE settings
    ADD COLUMN contact_from  TEXT NOT NULL DEFAULT 'everyone' CHECK (contact_from IN ('everyone', 'fits')),
    ADD COLUMN show_activity BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN hidden_words  TEXT[] NOT NULL DEFAULT '{}',
    ADD COLUMN quiet_hours   BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN time_zone     TEXT NOT NULL DEFAULT 'Asia/Colombo';

-- When their app was last open. Shown to matches only, if both people allow it.
ALTER TABLE profiles ADD COLUMN last_active_at TIMESTAMPTZ;
