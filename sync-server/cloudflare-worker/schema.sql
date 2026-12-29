-- Schema for Cloudflare D1 (free tier: 5 GB, max 2 MB per row/BLOB).
-- The Worker also auto-creates these tables on first request, so manual execution is optional.
-- Payloads are split into 512 KB chunks so large SQLite files never hit the 2 MB row limit.

CREATE TABLE IF NOT EXISTS sync_config (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sync_files (
  name TEXT PRIMARY KEY,
  modified_time TEXT NOT NULL,
  size INTEGER NOT NULL,
  chunk_count INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS sync_chunks (
  name TEXT NOT NULL,
  idx INTEGER NOT NULL,
  data BLOB NOT NULL,
  PRIMARY KEY (name, idx),
  FOREIGN KEY (name) REFERENCES sync_files(name) ON DELETE CASCADE
);
