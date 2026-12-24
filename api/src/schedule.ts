// Rent schedule from the agreement terms, helper payment rows, and what's due / reminders.

import { notifyOthers } from "./push";

export interface Term { id: number; rental_id: number | null; start_date: string; end_date: string; monthly_rent: number; due_day: number; notes?: string | null }
type Row = Record<string, unknown>;

// ---- date helpers (all dates are plain YYYY-MM-DD strings, compared lexically) ----
const pad = (n: number) => String(n).padStart(2, "0");
const daysInMonth = (y: number, m: number) => new Date(Date.UTC(y, m, 0)).getUTCDate();
const ymd = (y: number, m: number, d: number) => `${y}-${pad(m)}-${pad(d)}`;
const parse = (s: string) => s.split("-").map(Number) as [number, number, number];
const dayDiff = (a: string, b: string) => (Date.UTC(...toUTC(b)) - Date.UTC(...toUTC(a))) / 86400000;
const toUTC = (s: string): [number, number, number] => { const [y, m, d] = parse(s); return [y, m - 1, d]; };
const max = (a: string, b: string) => (a > b ? a : b);
const min = (a: string, b: string) => (a < b ? a : b);
const monthName = (ym: string) => { const [y, m] = ym.split("-").map(Number); return new Date(Date.UTC(y, m - 1, 1)).toLocaleString("en-IN", { month: "short", year: "numeric", timeZone: "UTC" }); };
const dayMonth = (d: string) => { const [y, m, dd] = parse(d); return new Date(Date.UTC(y, m - 1, dd)).toLocaleString("en-IN", { day: "numeric", month: "short", timeZone: "UTC" }); };
const rupees = (n: number) => `₹${Math.round(n).toLocaleString("en-IN")}`;

export function monthsBetween(start: string, end: string): string[] {
  const out: string[] = [];
  let [y, m] = parse(start);
  const [ey, em] = parse(end);
  while (y < ey || (y === ey && m <= em)) {
    out.push(`${y}-${pad(m)}`);
    if (++m > 12) { m = 1; y++; }
  }
  return out;
}

/** Today's date in India (the job runs on UTC). */
export function todayIST(now = new Date()): string {
  const d = new Date(now.getTime() + 5.5 * 3600_000);
  return ymd(d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate());
}

/** A home's rent periods (all its rentals). */
export async function loadTerms(db: D1Database, home: number): Promise<Term[]> {
  const { results } = await db.prepare(`SELECT * FROM rent_terms WHERE home_id = ? ORDER BY start_date`).bind(home).all<Term>();
  return results;
}

export function agreementOf(terms: Term[]) {
  if (!terms.length) return null;
  const start = terms.reduce((a, t) => min(a, t.start_date), terms[0].start_date);
  const end = terms.reduce((a, t) => max(a, t.end_date), terms[0].end_date);
  return { start, end, months: monthsBetween(start, end) };
}

/** The agreement's months, or – for a family with no rent agreement – the 12 months around today. */
export function monthsOrRecent(ag: { months: string[] } | null, today = todayIST()): string[] {
  if (ag?.months.length) return ag.months;
  const [y, m] = today.split("-").map(Number);
  const start = new Date(Date.UTC(y, m - 1 - 5, 1)), end = new Date(Date.UTC(y, m - 1 + 6, 1));
  return monthsBetween(`${start.getUTCFullYear()}-${pad(start.getUTCMonth() + 1)}-01`, `${end.getUTCFullYear()}-${pad(end.getUTCMonth() + 1)}-01`);
}

/** Rent for one calendar month: each term contributes rent × days covered ÷ days in month. */
export function monthRent(ym: string, terms: Term[]) {
  const [y, m] = ym.split("-").map(Number);
  const dim = daysInMonth(y, m);
  const mStart = ymd(y, m, 1), mEnd = ymd(y, m, dim);
  const parts: { from: string; to: string; rent: number; amount: number; dueDay: number }[] = [];
  for (const t of terms) {
    const from = max(mStart, t.start_date), to = min(mEnd, t.end_date);
    if (from > to) continue;
    const days = dayDiff(from, to) + 1;
    parts.push({ from, to, rent: t.monthly_rent, amount: (t.monthly_rent * days) / dim, dueDay: t.due_day });
  }
  if (!parts.length) return null;
  parts.sort((a, b) => (a.from < b.from ? -1 : 1));
  const from = parts[0].from, to = parts[parts.length - 1].to;
  const partial = from > mStart || to < mEnd;
  const note = parts.length > 1
    ? parts.map((p) => `${parse(p.from)[2]}–${parse(p.to)[2]} ${monthName(ym).split(" ")[0]} @ ${rupees(p.rent)}`).join(" + ")
    : null;
  return { from, to, amount: Math.round(parts.reduce((a, p) => a + p.amount, 0)), partial, note, dueDay: parts[0].dueDay };
}

/**
 * Make each home's Rent rows match its rent periods. Unpaid months are created / updated / removed;
 * months already PAID or PARTIALLY PAID (or with money paid) are never touched.
 */
export async function syncRentSchedule(db: D1Database, fam: number, home: number): Promise<{ added: number; updated: number; removed: number }> {
  const allTerms = await loadTerms(db, home);
  const { results: rows } = await db.prepare(`SELECT * FROM rental_payments WHERE home_id = ? AND type = 'Rent'`).bind(home).all<Row>();
  const key = (home: unknown, ym: string) => `${home ?? "none"}:${ym}`;
  const existing = new Map<string, Row>();
  for (const r of rows) if (r.from_date) existing.set(key(r.rental_id, String(r.from_date).slice(0, 7)), r);
  const locked = (r: Row) => r.status !== "TO PAY" || r.amount_paid != null;

  const stmts: D1PreparedStatement[] = [];
  let added = 0, updated = 0, removed = 0;
  const wanted = new Set<string>();
  const rentals = [...new Set(allTerms.map((t) => t.rental_id))];
  for (const rental of rentals) {
    const terms = allTerms.filter((t) => t.rental_id === rental);
    for (const ym of agreementOf(terms)?.months ?? []) {
      const mr = monthRent(ym, terms);
      if (!mr) continue;
      wanted.add(key(rental, ym));
      const item = `Rent – ${monthName(ym)}${mr.partial ? " (part month)" : ""}`;
      const ex = existing.get(key(rental, ym));
      if (!ex) {
        stmts.push(db.prepare(`INSERT INTO rental_payments (family_id, home_id, rental_id, item, type, from_date, to_date, amount, status, notes) VALUES (?, ?, ?, ?, 'Rent', ?, ?, ?, 'TO PAY', ?)`)
          .bind(fam, home, rental, item, mr.from, mr.to, mr.amount, mr.note));
        added++;
      } else if (!locked(ex) && (ex.item !== item || ex.from_date !== mr.from || ex.to_date !== mr.to || ex.amount !== mr.amount || (mr.note && ex.notes !== mr.note))) {
        stmts.push(db.prepare(`UPDATE rental_payments SET item = ?, from_date = ?, to_date = ?, amount = ?, notes = COALESCE(?, notes), updated_at = datetime('now') WHERE id = ?`)
          .bind(item, mr.from, mr.to, mr.amount, mr.note, ex.id));
        updated++;
      }
    }
  }
  for (const [k, r] of existing) {
    if (!wanted.has(k) && !locked(r)) {
      stmts.push(db.prepare(`DELETE FROM rental_payments WHERE id = ?`).bind(r.id));
      removed++;
    }
  }
  if (stmts.length) await db.batch(stmts);
  return { added, updated, removed };
}

export interface RentalCycle extends Row { id: number; nickname: string; start: string | null; end: string | null; months: string[] }

/** A home's rentals (rented places) with their cycle (first → last day of their rent periods) and which is current. */
export async function rentalsWithCycles(db: D1Database, home: number): Promise<{ rentals: RentalCycle[]; currentRentalId: number | null }> {
  const terms = await loadTerms(db, home);
  const { results } = await db.prepare(`SELECT * FROM rentals WHERE home_id = ? ORDER BY id`).bind(home).all<Row>();
  const today = todayIST();
  const homes: RentalCycle[] = results.map((h) => {
    const ag = agreementOf(terms.filter((t) => t.rental_id === h.id));
    return { ...h, id: Number(h.id), nickname: String(h.nickname), start: ag?.start ?? null, end: ag?.end ?? null, months: ag?.months ?? [] };
  });
  const current = homes.find((h) => h.start && h.end && h.start <= today && today <= h.end)
    ?? [...homes].filter((h) => h.end && h.start! <= today).sort((a, b) => (a.end! < b.end! ? 1 : -1))[0]  // most recent past home
    ?? [...homes].filter((h) => h.start).sort((a, b) => (a.start! > b.start! ? 1 : -1))[0]               // a future home
    ?? homes[homes.length - 1] ?? null;
  return { rentals: homes, currentRentalId: current?.id ?? null };
}

/** One payment row per helper per month of the agreement (from their start month, else the first full month). */
export async function syncHelperSchedule(db: D1Database, fam: number, home: number) {
  // Rented home: the rent agreement's months. Owned home (or no agreement): rolling – up to next month
  // (the daily job keeps extending it).
  let ag = agreementOf(await loadTerms(db, home));
  if (!ag) {
    const t = todayIST();
    const next = nextMonth(t.slice(0, 7));
    const first = await db.prepare(`SELECT MIN(COALESCE(start_date, date(updated_at))) s FROM helpers WHERE home_id = ?`).bind(home).first<{ s: string | null }>();
    const start = `${(first?.s ?? t).slice(0, 7)}-01`;
    ag = { start, end: `${next}-28`, months: monthsBetween(start, `${next}-01`) };
  }
  const { results: helpers } = await db.prepare(`SELECT role, start_date FROM helpers WHERE home_id = ?`).bind(home).all<{ role: string; start_date: string | null }>();
  const firstFull = ag.start.endsWith("-01") ? ag.start.slice(0, 7) : ag.months[1] ?? ag.months[0];
  const last = ag.end.slice(0, 7);
  const stmts: D1PreparedStatement[] = [];
  for (const h of helpers) {
    const first = h.start_date ? max(h.start_date.slice(0, 7), ag.start.slice(0, 7)) : firstFull;
    for (const ym of ag.months) {
      if (ym >= first && ym <= last) {
        stmts.push(db.prepare(`INSERT OR IGNORE INTO helper_payments (family_id, home_id, month, role, status) VALUES (?, ?, ?, ?, 'TO PAY')`).bind(fam, home, ym, h.role));
      }
    }
    // drop untouched rows outside the range (e.g. after shortening the agreement)
    stmts.push(db.prepare(`DELETE FROM helper_payments WHERE home_id = ? AND role = ? AND (month < ? OR month > ?)
      AND status = 'TO PAY' AND amount_paid IS NULL AND paid_on IS NULL AND paid_by IS NULL AND notes IS NULL`).bind(home, h.role, first, last));
  }
  if (stmts.length) await db.batch(stmts);
}

export interface DueItem { kind: "rent" | "helper"; label: string; month: string; amount: number; due: string; from: string; status: string }

const nextMonth = (ym: string) => { let [y, m] = ym.split("-").map(Number); if (++m > 12) { m = 1; y++; } return `${y}-${pad(m)}`; };
const prevMonth = (ym: string) => { let [y, m] = ym.split("-").map(Number); if (--m < 1) { m = 12; y--; } return `${y}-${pad(m)}`; };
const dueDate = (ym: string, day: number) => { const [y, m] = ym.split("-").map(Number); return ymd(y, m, Math.min(day, daysInMonth(y, m))); };

/**
 * Unpaid rent and helper pay falling due in month `ym` (plus older ones still unpaid = overdue).
 * Rent is paid in arrears: rent FOR December is due by the pay-by day IN January.
 * Helper pay for a month is due by their pay-by day in that same month.
 */
export async function dueFor(db: D1Database, home: number, ym: string): Promise<DueItem[]> {
  const terms = await loadTerms(db, home);
  const items: DueItem[] = [];

  const rent = await db.prepare(`SELECT * FROM rental_payments WHERE home_id = ? AND type = 'Rent' AND status != 'PAID' AND substr(from_date, 1, 7) <= ?`)
    .bind(home, prevMonth(ym)).all<Row>();
  for (const r of rent.results) {
    const from = String(r.from_date), rentMonth = from.slice(0, 7), payMonth = nextMonth(rentMonth);
    const term = terms.find((t) => t.rental_id === r.rental_id && t.start_date <= from && from <= t.end_date) ?? terms[0];
    const left = Number(r.amount ?? 0) - Number(r.amount_paid ?? 0);
    items.push({ kind: "rent", label: `Rent for ${monthName(rentMonth)}`, month: rentMonth, amount: left,
      due: dueDate(payMonth, term?.due_day ?? 5), from: `${payMonth}-01`, status: String(r.status) });
  }

  const hp = await db.prepare(`SELECT p.month, p.role, p.status, p.amount_paid, COALESCE(p.amount_due, h.monthly_pay) AS due_amt, h.due_day
      FROM helper_payments p JOIN helpers h ON h.role = p.role AND h.home_id = p.home_id
      WHERE p.home_id = ? AND p.month <= ? AND p.status != 'PAID'`).bind(home, ym).all<Row>();
  for (const p of hp.results) {
    if (p.due_day == null) continue; // no pay-by day set → no reminder
    const m = String(p.month);
    const left = Number(p.due_amt ?? 0) - Number(p.amount_paid ?? 0);
    items.push({ kind: "helper", label: `${p.role} pay for ${monthName(m)}`, month: m, amount: left,
      due: dueDate(m, Number(p.due_day)), from: `${m}-01`, status: String(p.status) });
  }
  return items.sort((a, b) => (a.due < b.due ? -1 : 1));
}

/** Items to remind about today: inside their window (1st / start of the period → due date) and not paid. */
export async function dueToday(db: D1Database, home: number, today = todayIST()): Promise<DueItem[]> {
  return (await dueFor(db, home, today.slice(0, 7))).filter((i) => i.from <= today && today <= i.due);
}

export const describeDue = (i: DueItem) =>
  `${i.label}${i.amount > 0 ? ` – ${rupees(i.amount)}${i.status === "PARTIALLY PAID" ? " left" : ""}` : ""} due by ${dayMonth(i.due)}`;

/** Daily job: for every home, one combined reminder (feed + push to that home's members) if anything is due. */
export async function runReminders(db: D1Database, fcm: string | undefined, now = new Date()) {
  const today = todayIST(now);
  const { results: homes } = await db.prepare(`SELECT id, family_id FROM homes`).all<{ id: number; family_id: number }>();
  const out: Record<number, unknown> = {};
  for (const { id: home, family_id: fam } of homes) {
    await syncHelperSchedule(db, fam, home).catch((e) => console.error("helper rows", home, e)); // keep monthly rows rolling
    const items = await dueToday(db, home, today);
    if (!items.length) { out[home] = { sent: false, items: 0 }; continue; }
    const summary = `Reminder: ${items.map(describeDue).join("; ")}`;
    const ins = await db.prepare(`INSERT OR IGNORE INTO reminder_log (home_id, day, summary) VALUES (?, ?, ?)`).bind(home, today, summary).run();
    if (!ins.meta.changes) { out[home] = { sent: false, items: items.length, reason: "already sent today" }; continue; }
    await db.prepare(`INSERT INTO activity (family_id, home_id, user_id, actor, action, resource, summary) VALUES (?, ?, NULL, 'Reminder', 'reminder', 'reminders', ?)`).bind(fam, home, summary).run();
    await notifyOthers(db, fcm, home, null, items.length === 1 ? "Payment due" : `${items.length} payments due`, items.map(describeDue).join("\n"), "/");
    out[home] = { sent: true, items: items.length };
  }
  return out;
}

const ADDRESS = ["address_line", "area", "city", "pincode", "map_url"] as const;
/**
 * One address per home: a rented home's address + map pin are kept equal on the home and its current
 * rental. `from` is the side that was just edited. (A future rental – after a move – takes over once
 * its rent period starts and it becomes current.)
 */
export async function syncHomeAddress(db: D1Database, home: number, from: "rental" | "home") {
  const h = await db.prepare(`SELECT * FROM homes WHERE id = ?`).bind(home).first<Row>();
  if (!h || h.ownership === "owned") return;
  const { rentals, currentRentalId } = await rentalsWithCycles(db, home);
  const r = rentals.find((x) => x.id === currentRentalId);
  if (!r) return;
  const src = from === "rental" ? r : h;
  const sql = `UPDATE ${from === "rental" ? "homes" : "rentals"} SET ${ADDRESS.map((c) => `${c} = ?`).join(", ")} WHERE id = ?`;
  await db.prepare(sql).bind(...ADDRESS.map((c) => (src[c] ?? null) as string | null), from === "rental" ? home : r.id).run();
}
