-- Home expenses: one table per kind of expense, mirroring the old "New Home Setup" workbook.
-- Money is stored in whole rupees (INTEGER). Dates are 'YYYY-MM-DD', months are 'YYYY-MM'.

CREATE TABLE users (
  id            INTEGER PRIMARY KEY,
  username      TEXT NOT NULL UNIQUE,          -- login name, lower case (asha, ravi)
  display_name  TEXT NOT NULL,                 -- what "Paid by" shows (Asha, Ravi)
  password_hash TEXT NOT NULL,                 -- pbkdf2$<iterations>$<salt b64>$<hash b64>
  income_share  REAL NOT NULL DEFAULT 0,       -- 0.7 / 0.3; the fair split uses these
  created_at    TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Key/value settings: monthly_rent, agreement_start, agreement_end
CREATE TABLE settings (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

-- One-time setup purchases (was the "Shopping list" / "Setup (one-time)" tab)
CREATE TABLE setup_items (
  id         INTEGER PRIMARY KEY,
  item       TEXT NOT NULL,
  status     TEXT NOT NULL DEFAULT 'TO ORDER'
             CHECK (status IN ('TO ORDER','ADDED TO CART','ORDERED','RECEIVED','ALREADY HAVE')),
  cost       INTEGER,
  details    TEXT,
  category   TEXT,
  priority   TEXT CHECK (priority IN ('Must have','Optional') OR priority IS NULL),
  bought_by  TEXT,                              -- a person's display name, or 'From home'
  notes      TEXT,
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Deposit, agent fee, rent schedule, deposit deduction (was "Home rental")
CREATE TABLE rental_payments (
  id          INTEGER PRIMARY KEY,
  item        TEXT NOT NULL,
  type        TEXT NOT NULL CHECK (type IN ('One-time','Rent')),
  refundable  INTEGER NOT NULL DEFAULT 0,       -- 1 = refundable deposit (left out of the fair split)
  from_date   TEXT,
  to_date     TEXT,
  amount      INTEGER,
  amount_paid INTEGER,
  status      TEXT NOT NULL DEFAULT 'TO PAY' CHECK (status IN ('TO PAY','PARTIALLY PAID','PAID')),
  paid_on     TEXT,
  paid_by     TEXT,
  notes       TEXT,
  updated_at  TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Monthly bills, one row per bill (was the "Bills & utilities" grid)
CREATE TABLE bills (
  id         INTEGER PRIMARY KEY,
  month      TEXT NOT NULL,                     -- YYYY-MM
  kind       TEXT NOT NULL CHECK (kind IN ('Electricity','Gas','WiFi / internet','Mobile recharge','Other')),
  amount     INTEGER NOT NULL,
  paid_on    TEXT,
  paid_by    TEXT,
  notes      TEXT,
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Groceries, supplies, repairs (was "Household expenses", one table per month)
CREATE TABLE household_expenses (
  id         INTEGER PRIMARY KEY,
  month      TEXT NOT NULL,                     -- YYYY-MM the expense belongs to
  date       TEXT,
  item       TEXT NOT NULL,
  details    TEXT,
  category   TEXT,
  amount     INTEGER,
  paid_by    TEXT,
  notes      TEXT,
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Helpers and their monthly pay (was the rates table on "Helpers")
CREATE TABLE helpers (
  id          INTEGER PRIMARY KEY,
  role        TEXT NOT NULL UNIQUE,             -- Cook, Vessel cleaner, Car/bike cleaner
  name        TEXT,
  monthly_pay INTEGER,
  start_date  TEXT,
  notes       TEXT,
  updated_at  TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Monthly helper payments (was the payments table on "Helpers")
CREATE TABLE helper_payments (
  id          INTEGER PRIMARY KEY,
  month       TEXT NOT NULL,                    -- YYYY-MM
  role        TEXT NOT NULL,
  amount_due  INTEGER,                          -- NULL = use the helper's monthly pay
  amount_paid INTEGER,
  status      TEXT NOT NULL DEFAULT 'TO PAY' CHECK (status IN ('TO PAY','PARTIALLY PAID','PAID')),
  paid_on     TEXT,
  paid_by     TEXT,
  notes       TEXT,
  updated_at  TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (month, role)
);

CREATE INDEX idx_bills_month ON bills(month);
CREATE INDEX idx_household_month ON household_expenses(month);
CREATE INDEX idx_helper_payments_month ON helper_payments(month);
