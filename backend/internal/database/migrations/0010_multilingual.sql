-- "Multilingual" is English with the horoscope words in Tamil and Sinhala. New
-- profiles start with it.
ALTER TABLE settings DROP CONSTRAINT settings_language_check;
ALTER TABLE settings ADD CONSTRAINT settings_language_check CHECK (language IN ('mul', 'en', 'si', 'ta'));
ALTER TABLE settings ALTER COLUMN language SET DEFAULT 'mul';
