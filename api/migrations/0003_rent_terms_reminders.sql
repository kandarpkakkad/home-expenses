-- Rent agreement terms (rent amount + pay-by day per period), helper pay-by day, payment reminders.

-- One row per rent period. Extending the agreement or changing the rent = adding a term.
CREATE TABLE rent_terms (
  id           INTEGER PRIMARY KEY,
  start_date   TEXT NOT NULL,                                  -- YYYY-MM-DD
  end_date     TEXT NOT NULL,                                  -- YYYY-MM-DD (inclusive)
  monthly_rent INTEGER NOT NULL CHECK (monthly_rent > 0),
  due_day      INTEGER NOT NULL DEFAULT 5 CHECK (due_day BETWEEN 1 AND 28),  -- pay by this day each month
  notes        TEXT,
  updated_at   TEXT NOT NULL DEFAULT (datetime('now')),
  CHECK (start_date <= end_date)
);

-- An agreement stored in the older settings keys becomes the first rent period (pay by the 5th).
INSERT INTO rent_terms (start_date, end_date, monthly_rent, due_day)
SELECT (SELECT value FROM settings WHERE key = 'agreement_start'),
       (SELECT value FROM settings WHERE key = 'agreement_end'),
       CAST((SELECT value FROM settings WHERE key = 'monthly_rent') AS INTEGER),
       5
WHERE EXISTS (SELECT 1 FROM settings WHERE key = 'agreement_start')
  AND EXISTS (SELECT 1 FROM settings WHERE key = 'agreement_end')
  AND EXISTS (SELECT 1 FROM settings WHERE key = 'monthly_rent');
DELETE FROM settings WHERE key IN ('monthly_rent', 'agreement_start', 'agreement_end');

-- Pay-by day for each helper (NULL = no reminders until it's set).
ALTER TABLE helpers ADD COLUMN due_day INTEGER CHECK (due_day IS NULL OR due_day BETWEEN 1 AND 28);

-- Activity entries can now come from the system (reminders): user_id becomes optional.
CREATE TABLE activity_new (
  id         INTEGER PRIMARY KEY,
  user_id    INTEGER REFERENCES users(id),   -- NULL = system (reminder)
  actor      TEXT NOT NULL,
  action     TEXT NOT NULL CHECK (action IN ('added','updated','deleted','reminder')),
  resource   TEXT NOT NULL,
  record_id  INTEGER,
  summary    TEXT NOT NULL,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
INSERT INTO activity_new SELECT id, user_id, actor, action, resource, record_id, summary, created_at FROM activity;
DROP TABLE activity;
ALTER TABLE activity_new RENAME TO activity;
CREATE INDEX idx_activity_created ON activity(id DESC);

-- One reminder push per day at most, even if the scheduled job runs twice.
CREATE TABLE reminder_log (
  day     TEXT PRIMARY KEY,                   -- YYYY-MM-DD (IST)
  summary TEXT NOT NULL,
  sent_at TEXT NOT NULL DEFAULT (datetime('now'))
);
