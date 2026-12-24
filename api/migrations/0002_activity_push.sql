-- Activity feed (in-app notifications) and push-notification device tokens.

CREATE TABLE activity (
  id         INTEGER PRIMARY KEY,
  user_id    INTEGER NOT NULL REFERENCES users(id),
  actor      TEXT NOT NULL,                 -- display name of who did it
  action     TEXT NOT NULL CHECK (action IN ('added','updated','deleted')),
  resource   TEXT NOT NULL,                 -- setup_items, rental_payments, ...
  record_id  INTEGER,
  summary    TEXT NOT NULL,                 -- e.g. "Asha marked Rent – Jan 2027 as paid (₹25,000)"
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_activity_created ON activity(id DESC);

-- Last activity id each user has seen; anything newer by someone else is unread.
CREATE TABLE activity_reads (
  user_id      INTEGER PRIMARY KEY REFERENCES users(id),
  last_read_id INTEGER NOT NULL DEFAULT 0
);

-- Firebase Cloud Messaging tokens, one per device/browser.
CREATE TABLE push_tokens (
  token      TEXT PRIMARY KEY,
  user_id    INTEGER NOT NULL REFERENCES users(id),
  platform   TEXT NOT NULL CHECK (platform IN ('android','web')),
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
