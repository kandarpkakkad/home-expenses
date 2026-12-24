-- Homes (rental cycles) with address / landlord / map pin; rent periods, rental payments and setup
-- purchases belong to a home. Settle-up records for the running fair-split balance. Purchase dates
-- for setup items (so period summaries can place them). Financial-year start in app_config.

CREATE TABLE homes (
  id             INTEGER PRIMARY KEY,
  family_id      INTEGER NOT NULL REFERENCES families(id),
  nickname       TEXT NOT NULL,              -- e.g. "Koramangala flat"
  address_line   TEXT,                       -- flat / building
  area           TEXT,
  city           TEXT,
  pincode        TEXT,
  landlord_name  TEXT,
  landlord_phone TEXT,
  map_url        TEXT,                       -- Google Maps link (shared pin or from "use my location")
  notes          TEXT,
  created_at     TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at     TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_homes_family ON homes(family_id);

ALTER TABLE rent_terms      ADD COLUMN home_id INTEGER;
ALTER TABLE rental_payments ADD COLUMN home_id INTEGER;
ALTER TABLE setup_items     ADD COLUMN home_id INTEGER;
ALTER TABLE setup_items     ADD COLUMN purchase_date TEXT;   -- set when an item is ordered / received
CREATE INDEX idx_terms_home   ON rent_terms(home_id);
CREATE INDEX idx_rental_home  ON rental_payments(home_id);
CREATE INDEX idx_setup_home   ON setup_items(home_id);

-- Every family that already has rent data gets one home holding it (details filled in from the app).
INSERT INTO homes (family_id, nickname)
SELECT DISTINCT family_id, 'Current home' FROM rent_terms
UNION SELECT DISTINCT family_id, 'Current home' FROM rental_payments;
UPDATE rent_terms      SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = rent_terms.family_id);
UPDATE rental_payments SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = rental_payments.family_id);
UPDATE setup_items     SET home_id = (SELECT MIN(h.id) FROM homes h WHERE h.family_id = setup_items.family_id);

-- Items already ordered / received: their last change is the best guess for when they were bought.
UPDATE setup_items SET purchase_date = date(updated_at) WHERE status IN ('ORDERED', 'RECEIVED') AND purchase_date IS NULL;

-- "Settle up": one person paying another back; the running balance starts fresh from there.
CREATE TABLE settlements (
  id         INTEGER PRIMARY KEY,
  family_id  INTEGER NOT NULL REFERENCES families(id),
  from_name  TEXT NOT NULL,                  -- who paid back
  to_name    TEXT NOT NULL,                  -- who received it
  amount     INTEGER NOT NULL CHECK (amount > 0),
  date       TEXT NOT NULL,
  notes      TEXT,
  created_by INTEGER REFERENCES users(id),
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX idx_settlements_family ON settlements(family_id, date);

-- Periods (quarter / half-year / year) follow the financial year starting in this month (4 = April).
INSERT OR IGNORE INTO app_config (key, value) VALUES ('year_start_month', '4');
