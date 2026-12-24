-- Family → Homes (households) → members. A home is a group of people living together; it keeps
-- its history when they move. Rented places become "rentals" (address, landlord, map pin, rent
-- periods) that belong to a home. Every expense belongs to a home; a member belongs to one home.

-- 1. Rented places: the table created in 0006 as `homes` becomes `rentals`.
ALTER TABLE homes RENAME TO rentals;
ALTER TABLE rentals ADD COLUMN home_id INTEGER;
ALTER TABLE rent_terms      RENAME COLUMN home_id TO rental_id;
ALTER TABLE rental_payments RENAME COLUMN home_id TO rental_id;
ALTER TABLE setup_items     RENAME COLUMN home_id TO rental_id;   -- which place a setup purchase was for (optional)

-- 2. Homes (households). Every family starts with one home holding everything it has today.
CREATE TABLE homes (
  id         INTEGER PRIMARY KEY,
  family_id  INTEGER NOT NULL REFERENCES families(id),
  name       TEXT NOT NULL,                 -- e.g. "Bengaluru home"
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_homes_family2 ON homes(family_id);

-- A home can be rented (rent, deposit, landlord: see rentals) or owned (no rent at all).
-- An owned home keeps its address and map pin here; a rented home's address is its current rental's.
ALTER TABLE homes ADD COLUMN ownership    TEXT NOT NULL DEFAULT 'rented' CHECK (ownership IN ('rented','owned'));
ALTER TABLE homes ADD COLUMN address_line TEXT;
ALTER TABLE homes ADD COLUMN area         TEXT;
ALTER TABLE homes ADD COLUMN city         TEXT;
ALTER TABLE homes ADD COLUMN pincode      TEXT;
ALTER TABLE homes ADD COLUMN map_url      TEXT;
ALTER TABLE homes ADD COLUMN notes        TEXT;
INSERT INTO homes (family_id, name) SELECT id, 'Home' FROM families;

-- How family-level expenses (e.g. family functions) are split – the family picks one:
--   'homes'   each home's share (homes.family_share), then inside a home by its members' shares
--   'members' each person's own family share (memberships.family_share)
ALTER TABLE families    ADD COLUMN split_mode TEXT NOT NULL DEFAULT 'homes' CHECK (split_mode IN ('homes','members'));
ALTER TABLE homes       ADD COLUMN family_share REAL NOT NULL DEFAULT 0;
ALTER TABLE memberships ADD COLUMN family_share REAL NOT NULL DEFAULT 0;
UPDATE homes SET family_share = 1;                          -- one home per family so far: it carries everything
UPDATE memberships SET family_share = income_share;         -- and each person's family share equals their home share

-- 3. Members, invites and every kind of data belong to a home (the family's first home for now).
ALTER TABLE memberships        ADD COLUMN home_id INTEGER;
ALTER TABLE invites            ADD COLUMN home_id INTEGER;
ALTER TABLE rent_terms         ADD COLUMN home_id INTEGER;
ALTER TABLE rental_payments    ADD COLUMN home_id INTEGER;
ALTER TABLE setup_items        ADD COLUMN home_id INTEGER;
ALTER TABLE bills              ADD COLUMN home_id INTEGER;
ALTER TABLE household_expenses ADD COLUMN home_id INTEGER;
ALTER TABLE settlements        ADD COLUMN home_id INTEGER;
ALTER TABLE activity           ADD COLUMN home_id INTEGER;
UPDATE rentals            SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = rentals.family_id);
UPDATE memberships        SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = memberships.family_id);
UPDATE invites            SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = invites.family_id);
UPDATE rent_terms         SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = rent_terms.family_id);
UPDATE rental_payments    SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = rental_payments.family_id);
UPDATE setup_items        SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = setup_items.family_id);
UPDATE bills              SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = bills.family_id);
UPDATE household_expenses SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = household_expenses.family_id);
UPDATE settlements        SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = settlements.family_id);
UPDATE activity           SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = activity.family_id);
CREATE INDEX idx_rentals_home    ON rentals(home_id);
CREATE INDEX idx_members_home    ON memberships(home_id);
CREATE INDEX idx_terms_home2     ON rent_terms(home_id);
CREATE INDEX idx_rental_home2    ON rental_payments(home_id);
CREATE INDEX idx_setup_home2     ON setup_items(home_id);
CREATE INDEX idx_bills_home      ON bills(home_id, month);
CREATE INDEX idx_household_home  ON household_expenses(home_id, month);
CREATE INDEX idx_settle_home     ON settlements(home_id, date);
CREATE INDEX idx_activity_home   ON activity(home_id, id DESC);

-- 4. Helpers and their monthly payments are unique per home (two homes can both have a "Cook").
CREATE TABLE helpers_new (
  id          INTEGER PRIMARY KEY,
  family_id   INTEGER NOT NULL,
  home_id     INTEGER NOT NULL,
  role        TEXT NOT NULL,
  name        TEXT,
  monthly_pay INTEGER,
  due_day     INTEGER CHECK (due_day IS NULL OR due_day BETWEEN 1 AND 28),
  start_date  TEXT,
  notes       TEXT,
  updated_at  TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (home_id, role)
);
INSERT INTO helpers_new (id, family_id, home_id, role, name, monthly_pay, due_day, start_date, notes, updated_at)
SELECT id, family_id, (SELECT MIN(h.id) FROM homes h WHERE h.family_id = helpers.family_id), role, name, monthly_pay, due_day, start_date, notes, updated_at FROM helpers;
DROP TABLE helpers;
ALTER TABLE helpers_new RENAME TO helpers;

CREATE TABLE helper_payments_new (
  id          INTEGER PRIMARY KEY,
  family_id   INTEGER NOT NULL,
  home_id     INTEGER NOT NULL,
  month       TEXT NOT NULL,
  role        TEXT NOT NULL,
  amount_due  INTEGER,
  amount_paid INTEGER,
  status      TEXT NOT NULL DEFAULT 'TO PAY' CHECK (status IN ('TO PAY','PARTIALLY PAID','PAID')),
  paid_on     TEXT,
  paid_by     TEXT,
  notes       TEXT,
  updated_at  TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (home_id, month, role)
);
INSERT INTO helper_payments_new (id, family_id, home_id, month, role, amount_due, amount_paid, status, paid_on, paid_by, notes, updated_at)
SELECT id, family_id, (SELECT MIN(h.id) FROM homes h WHERE h.family_id = helper_payments.family_id), month, role, amount_due, amount_paid, status, paid_on, paid_by, notes, updated_at FROM helper_payments;
DROP TABLE helper_payments;
ALTER TABLE helper_payments_new RENAME TO helper_payments;
CREATE INDEX idx_helper_payments_home ON helper_payments(home_id, month);

-- 5. One reminder per home per day.
CREATE TABLE reminder_log_new (
  home_id INTEGER NOT NULL,
  day     TEXT NOT NULL,
  summary TEXT NOT NULL,
  sent_at TEXT NOT NULL DEFAULT (datetime('now')),
  PRIMARY KEY (home_id, day)
);
INSERT INTO reminder_log_new (home_id, day, summary, sent_at)
SELECT (SELECT MIN(h.id) FROM homes h WHERE h.family_id = reminder_log.family_id), day, summary, sent_at FROM reminder_log
WHERE EXISTS (SELECT 1 FROM homes h WHERE h.family_id = reminder_log.family_id);
DROP TABLE reminder_log;
ALTER TABLE reminder_log_new RENAME TO reminder_log;
