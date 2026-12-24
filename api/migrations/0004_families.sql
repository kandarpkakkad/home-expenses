-- Multi-family: families, memberships (one person can be in several families), invites,
-- password resets, and a family_id on every piece of data.
-- Data that existed before families becomes family 1 (renamed in the app); the first user is its owner.

CREATE TABLE families (
  id         INTEGER PRIMARY KEY,
  name       TEXT NOT NULL,
  created_by INTEGER REFERENCES users(id),
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE memberships (
  user_id      INTEGER NOT NULL REFERENCES users(id),
  family_id    INTEGER NOT NULL REFERENCES families(id),
  role         TEXT NOT NULL DEFAULT 'member' CHECK (role IN ('owner','member')),
  income_share REAL NOT NULL DEFAULT 0,          -- this person's share of this family's expenses
  joined_at    TEXT NOT NULL DEFAULT (datetime('now')),
  PRIMARY KEY (user_id, family_id)
);
CREATE INDEX idx_memberships_family ON memberships(family_id);

-- Email for sign-up and "forgot password". Usernames stay the login and are unique everywhere.
ALTER TABLE users ADD COLUMN email TEXT;
ALTER TABLE users ADD COLUMN last_family_id INTEGER;   -- reopened after signing in
CREATE UNIQUE INDEX idx_users_email ON users(lower(email)) WHERE email IS NOT NULL;

INSERT INTO families (id, name, created_by)
SELECT 1, 'My family', (SELECT MIN(id) FROM users)
WHERE EXISTS (SELECT 1 FROM users);

INSERT INTO memberships (user_id, family_id, role, income_share)
SELECT id, 1, CASE WHEN id = (SELECT MIN(id) FROM users) THEN 'owner' ELSE 'member' END, income_share
FROM users WHERE EXISTS (SELECT 1 FROM families WHERE id = 1);

-- ---- family_id on simple tables (no uniqueness involved) ----
ALTER TABLE setup_items        ADD COLUMN family_id INTEGER NOT NULL DEFAULT 1;
ALTER TABLE rental_payments    ADD COLUMN family_id INTEGER NOT NULL DEFAULT 1;
ALTER TABLE bills              ADD COLUMN family_id INTEGER NOT NULL DEFAULT 1;
ALTER TABLE household_expenses ADD COLUMN family_id INTEGER NOT NULL DEFAULT 1;
ALTER TABLE rent_terms         ADD COLUMN family_id INTEGER NOT NULL DEFAULT 1;
ALTER TABLE activity           ADD COLUMN family_id INTEGER NOT NULL DEFAULT 1;
CREATE INDEX idx_setup_family     ON setup_items(family_id);
CREATE INDEX idx_rental_family    ON rental_payments(family_id);
CREATE INDEX idx_bills_family     ON bills(family_id, month);
CREATE INDEX idx_household_family ON household_expenses(family_id, month);
CREATE INDEX idx_terms_family     ON rent_terms(family_id);
CREATE INDEX idx_activity_family  ON activity(family_id, id DESC);

-- ---- tables whose uniqueness must become per family: rebuild them ----
CREATE TABLE helpers_new (
  id          INTEGER PRIMARY KEY,
  family_id   INTEGER NOT NULL DEFAULT 1,
  role        TEXT NOT NULL,
  name        TEXT,
  monthly_pay INTEGER,
  due_day     INTEGER CHECK (due_day IS NULL OR due_day BETWEEN 1 AND 28),
  start_date  TEXT,
  notes       TEXT,
  updated_at  TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (family_id, role)
);
INSERT INTO helpers_new (id, family_id, role, name, monthly_pay, due_day, start_date, notes, updated_at)
SELECT id, 1, role, name, monthly_pay, due_day, start_date, notes, updated_at FROM helpers;
DROP TABLE helpers;
ALTER TABLE helpers_new RENAME TO helpers;

CREATE TABLE helper_payments_new (
  id          INTEGER PRIMARY KEY,
  family_id   INTEGER NOT NULL DEFAULT 1,
  month       TEXT NOT NULL,
  role        TEXT NOT NULL,
  amount_due  INTEGER,
  amount_paid INTEGER,
  status      TEXT NOT NULL DEFAULT 'TO PAY' CHECK (status IN ('TO PAY','PARTIALLY PAID','PAID')),
  paid_on     TEXT,
  paid_by     TEXT,
  notes       TEXT,
  updated_at  TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (family_id, month, role)
);
INSERT INTO helper_payments_new (id, family_id, month, role, amount_due, amount_paid, status, paid_on, paid_by, notes, updated_at)
SELECT id, 1, month, role, amount_due, amount_paid, status, paid_on, paid_by, notes, updated_at FROM helper_payments;
DROP TABLE helper_payments;
ALTER TABLE helper_payments_new RENAME TO helper_payments;
CREATE INDEX idx_helper_payments_family ON helper_payments(family_id, month);

CREATE TABLE settings_new (
  family_id INTEGER NOT NULL DEFAULT 1,
  key       TEXT NOT NULL,
  value     TEXT NOT NULL,
  PRIMARY KEY (family_id, key)
);
INSERT INTO settings_new (family_id, key, value) SELECT 1, key, value FROM settings;
DROP TABLE settings;
ALTER TABLE settings_new RENAME TO settings;

CREATE TABLE activity_reads_new (
  user_id      INTEGER NOT NULL REFERENCES users(id),
  family_id    INTEGER NOT NULL DEFAULT 1,
  last_read_id INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, family_id)
);
INSERT INTO activity_reads_new (user_id, family_id, last_read_id) SELECT user_id, 1, last_read_id FROM activity_reads;
DROP TABLE activity_reads;
ALTER TABLE activity_reads_new RENAME TO activity_reads;

CREATE TABLE reminder_log_new (
  family_id INTEGER NOT NULL DEFAULT 1,
  day       TEXT NOT NULL,
  summary   TEXT NOT NULL,
  sent_at   TEXT NOT NULL DEFAULT (datetime('now')),
  PRIMARY KEY (family_id, day)
);
INSERT INTO reminder_log_new (family_id, day, summary, sent_at) SELECT 1, day, summary, sent_at FROM reminder_log;
DROP TABLE reminder_log;
ALTER TABLE reminder_log_new RENAME TO reminder_log;

-- ---- invites, password resets, rate limiting ----
CREATE TABLE invites (
  code       TEXT PRIMARY KEY,                    -- short code shared on WhatsApp etc.
  family_id  INTEGER NOT NULL REFERENCES families(id),
  created_by INTEGER NOT NULL REFERENCES users(id),
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  expires_at TEXT NOT NULL,
  uses       INTEGER NOT NULL DEFAULT 0,
  max_uses   INTEGER NOT NULL DEFAULT 5,
  revoked    INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE password_resets (
  token_hash TEXT PRIMARY KEY,                    -- SHA-256 of the token; the token itself is never stored
  user_id    INTEGER NOT NULL REFERENCES users(id),
  created_by INTEGER REFERENCES users(id),        -- set when a family owner made the link
  expires_at TEXT NOT NULL,
  used_at    TEXT
);

CREATE TABLE auth_attempts (
  ip   TEXT NOT NULL,
  kind TEXT NOT NULL,                             -- signup / join / login_fail / forgot
  at   TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_auth_attempts ON auth_attempts(ip, kind, at);
