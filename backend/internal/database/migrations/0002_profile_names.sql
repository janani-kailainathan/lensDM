-- Others see only the first name until two people match.
ALTER TABLE profiles RENAME COLUMN display_name TO first_name;
ALTER TABLE profiles ADD COLUMN last_name TEXT NOT NULL DEFAULT '';

-- The date of birth lives in one place. It gives the age, drives the horoscope,
-- and must match the ID document. (No profiles exist yet, so no default.)
ALTER TABLE profiles ADD COLUMN date_of_birth DATE NOT NULL;
ALTER TABLE birth_details DROP COLUMN birth_date;
