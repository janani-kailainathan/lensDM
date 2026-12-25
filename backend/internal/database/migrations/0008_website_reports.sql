-- Someone without an account, reporting the same person twice, counts once.
CREATE UNIQUE INDEX reports_open_email_key ON reports (lower(reporter_email), profile_id)
    WHERE status = 'open' AND reporter_email IS NOT NULL;
