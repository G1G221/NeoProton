-- NeoProton problem reports (Cloudflare D1). No IP addresses, no user identifiers.
CREATE TABLE IF NOT EXISTS problems (
  signature TEXT PRIMARY KEY, kind TEXT, appid TEXT, exe TEXT, exit TEXT,
  count INTEGER, first_day TEXT, last_day TEXT, first_build TEXT, last_build TEXT, fixed_build TEXT);
CREATE TABLE IF NOT EXISTS samples (id INTEGER PRIMARY KEY, signature TEXT, day TEXT, report TEXT);
-- one row per day: how much was taken in, so that nobody can fill the database
CREATE TABLE IF NOT EXISTS days (day TEXT PRIMARY KEY, reports INTEGER, samples INTEGER, problems INTEGER);
CREATE INDEX IF NOT EXISTS samples_signature ON samples (signature);
