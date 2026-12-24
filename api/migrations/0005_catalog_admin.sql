-- Admin-managed catalog (categories, bill types, "Bought by" extras), category requests from
-- families, admins, app-wide configuration.

-- Bill types come from the catalog, so drop the fixed CHECK on `kind`.
CREATE TABLE bills_new (
  id         INTEGER PRIMARY KEY,
  family_id  INTEGER NOT NULL DEFAULT 1,
  month      TEXT NOT NULL,
  kind       TEXT NOT NULL,
  amount     INTEGER NOT NULL,
  paid_on    TEXT,
  paid_by    TEXT,
  notes      TEXT,
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);
INSERT INTO bills_new (id, family_id, month, kind, amount, paid_on, paid_by, notes, updated_at)
SELECT id, family_id, month, kind, amount, paid_on, paid_by, notes, updated_at FROM bills;
DROP TABLE bills;
ALTER TABLE bills_new RENAME TO bills;
CREATE INDEX idx_bills_family ON bills(family_id, month);

-- One row per choice. family_id NULL = offered to every family; otherwise only to that family.
CREATE TABLE catalog (
  id         INTEGER PRIMARY KEY,
  list       TEXT NOT NULL CHECK (list IN ('setup_categories','household_categories','bill_kinds','setup_sources')),
  name       TEXT NOT NULL,
  family_id  INTEGER REFERENCES families(id),
  active     INTEGER NOT NULL DEFAULT 1,
  sort       INTEGER NOT NULL DEFAULT 100,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE UNIQUE INDEX idx_catalog_unique ON catalog(list, lower(name), IFNULL(family_id, 0));

-- Neutral starter catalog for everyone.
INSERT INTO catalog (list, name, sort) VALUES
  ('setup_categories', 'Appliances', 10), ('setup_categories', 'Furniture', 20), ('setup_categories', 'Bedroom', 30),
  ('setup_categories', 'Kitchen tools', 40), ('setup_categories', 'Cookware', 50), ('setup_categories', 'Storage', 60),
  ('setup_categories', 'Tableware', 70), ('setup_categories', 'Cleaning', 80), ('setup_categories', 'Bathroom', 90),
  ('setup_categories', 'Other', 999),
  ('household_categories', 'Groceries', 10), ('household_categories', 'Fruits & vegetables', 20), ('household_categories', 'Milk & dairy', 30),
  ('household_categories', 'Kitchen supplies', 40), ('household_categories', 'Cleaning supplies', 50), ('household_categories', 'Toiletries', 60),
  ('household_categories', 'Pest control', 70), ('household_categories', 'Medicines', 80), ('household_categories', 'Repairs & maintenance', 90),
  ('household_categories', 'Other', 999),
  ('bill_kinds', 'Electricity', 10), ('bill_kinds', 'Gas', 20), ('bill_kinds', 'WiFi / internet', 30),
  ('bill_kinds', 'Mobile recharge', 40), ('bill_kinds', 'Water', 50), ('bill_kinds', 'Other', 999),
  ('setup_sources', 'From home', 10);

-- A family asks for a new choice; an admin approves it (for everyone or just that family) or rejects it.
CREATE TABLE category_requests (
  id           INTEGER PRIMARY KEY,
  family_id    INTEGER NOT NULL REFERENCES families(id),
  user_id      INTEGER NOT NULL REFERENCES users(id),
  list         TEXT NOT NULL CHECK (list IN ('setup_categories','household_categories','bill_kinds','setup_sources')),
  name         TEXT NOT NULL,
  note         TEXT,
  status       TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected')),
  scope        TEXT CHECK (scope IN ('global','family')),
  admin_note   TEXT,
  decided_by   INTEGER REFERENCES users(id),
  created_at   TEXT NOT NULL DEFAULT (datetime('now')),
  decided_at   TEXT
);
CREATE INDEX idx_requests_status ON category_requests(status, created_at);

-- Admins (set in the database, never in code) and disabled accounts.
ALTER TABLE users ADD COLUMN is_admin INTEGER NOT NULL DEFAULT 0;
ALTER TABLE users ADD COLUMN disabled INTEGER NOT NULL DEFAULT 0;

-- App-wide configuration, edited on the admin site.
CREATE TABLE app_config (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
INSERT INTO app_config (key, value) VALUES
  ('signup_open', '1'),          -- can new people create a family?
  ('invite_days', '7'),          -- how long an invite works
  ('invite_max_uses', '5'),      -- people per invite
  ('max_families_per_user', '10'),
  ('announcement', '');          -- banner shown to everyone in the app (empty = none)
