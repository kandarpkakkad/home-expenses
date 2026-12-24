// The Summary, computed the same way the old workbook did:
// - Setup counts everything priced; "spent" = ORDERED or RECEIVED.
// - Rent and helper pay count only once PAID or PARTIALLY PAID; one-time rental items count in full.
// - Bills and household expenses count as entered.
// - "due" lists unpaid rent / helper pay for the current month with due dates.
// - The fair split leaves out the refundable deposit and compares each person's
//   "paid + to pay" with their income share of the total.

import { agreementOf, dueFor, loadTerms, monthsBetween, monthsOrRecent, todayIST } from "./schedule";

const PAID = `('PAID','PARTIALLY PAID')`;

type Row = Record<string, unknown>;
const num = (v: unknown) => (typeof v === "number" ? v : Number(v ?? 0) || 0);

function byWho(rows: Row[]): Record<string, number> {
  const out: Record<string, number> = {};
  for (const r of rows) if (r.who) out[String(r.who)] = (out[String(r.who)] ?? 0) + num(r.v);
  return out;
}
function byMonth(rows: Row[]): Record<string, number> {
  const out: Record<string, number> = {};
  for (const r of rows) if (r.m) out[String(r.m)] = num(r.v);
  return out;
}
export async function buildSummary(db: D1Database, fam: number, home: number, range: { from: string; to: string } | null = null) {
  // Every query is limited to this home (bound as ?1); the fair split is between the home's members.
  const q = (sql: string) => db.prepare(sql).bind(home);
  const res = await db.batch([
    /* 0 */ q(`SELECT u.display_name, m.income_share FROM memberships m JOIN users u ON u.id = m.user_id
              WHERE m.home_id = ?1 ORDER BY m.income_share DESC, u.id`),
    /* 1 */ q(`SELECT key, value FROM settings WHERE family_id = (SELECT family_id FROM homes WHERE id = ?1)`),
    /* 2 */ q(`SELECT COALESCE(SUM(cost),0) total, COALESCE(SUM(CASE WHEN status IN ('ORDERED','RECEIVED') THEN cost END),0) paid FROM setup_items WHERE home_id = ?1`),
    /* 3 */ q(`SELECT COALESCE(SUM(CASE WHEN type='One-time' THEN amount WHEN status IN ${PAID} THEN amount END),0) total,
                     COALESCE(SUM(amount_paid),0) paid,
                     COALESCE(SUM(CASE WHEN refundable=1 THEN amount END),0) deposit FROM rental_payments WHERE home_id = ?1`),
    /* 4 */ q(`SELECT COALESCE(SUM(amount),0) total FROM bills WHERE home_id = ?1`),
    /* 5 */ q(`SELECT COALESCE(SUM(amount),0) total FROM household_expenses WHERE home_id = ?1`),
    /* 6 */ q(`SELECT COALESCE(SUM(CASE WHEN p.status IN ${PAID} THEN COALESCE(p.amount_due,h.monthly_pay) END),0) total,
                     COALESCE(SUM(p.amount_paid),0) paid
              FROM helper_payments p LEFT JOIN helpers h ON h.role = p.role AND h.home_id = p.home_id WHERE p.home_id = ?1`),
    // money actually paid, per person
    /* 7 */ q(`SELECT bought_by who, SUM(cost) v FROM setup_items WHERE home_id = ?1 AND status IN ('ORDERED','RECEIVED') GROUP BY bought_by`),
    /* 8 */ q(`SELECT paid_by who, SUM(amount_paid) v FROM rental_payments WHERE home_id = ?1 GROUP BY paid_by`),
    /* 9 */ q(`SELECT paid_by who, SUM(amount) v FROM bills WHERE home_id = ?1 GROUP BY paid_by`),
    /*10 */ q(`SELECT paid_by who, SUM(amount) v FROM household_expenses WHERE home_id = ?1 GROUP BY paid_by`),
    /*11 */ q(`SELECT paid_by who, SUM(amount_paid) v FROM helper_payments WHERE home_id = ?1 GROUP BY paid_by`),
    // paid + to pay, per person (fair split; refundable deposit left out)
    /*12 */ q(`SELECT bought_by who, SUM(cost) v FROM setup_items WHERE home_id = ?1 GROUP BY bought_by`),
    /*13 */ q(`SELECT paid_by who, SUM(CASE WHEN refundable=1 THEN 0 WHEN type='One-time' THEN amount WHEN status IN ${PAID} THEN amount ELSE 0 END) v
              FROM rental_payments WHERE home_id = ?1 GROUP BY paid_by`),
    /*14 */ q(`SELECT p.paid_by who, SUM(CASE WHEN p.status IN ${PAID} THEN COALESCE(p.amount_due,h.monthly_pay) ELSE 0 END) v
              FROM helper_payments p LEFT JOIN helpers h ON h.role = p.role AND h.home_id = p.home_id WHERE p.home_id = ?1 GROUP BY p.paid_by`),
    // monthly running costs (paid)
    /*15 */ q(`SELECT substr(from_date,1,7) m, SUM(amount_paid) v FROM rental_payments WHERE home_id = ?1 AND type='Rent' GROUP BY m`),
    /*16 */ q(`SELECT month m, SUM(amount) v FROM bills WHERE home_id = ?1 GROUP BY month`),
    /*17 */ q(`SELECT month m, SUM(amount) v FROM household_expenses WHERE home_id = ?1 GROUP BY month`),
    /*18 */ q(`SELECT month m, SUM(amount_paid) v FROM helper_payments WHERE home_id = ?1 GROUP BY month`),
    /*19 */ q(`SELECT COALESCE(category,'Other') category, SUM(cost) cost FROM setup_items WHERE home_id = ?1 AND cost > 0 GROUP BY 1 ORDER BY 2 DESC`),
    // settle-ups: paying someone back moves the running balance
    /*20 */ q(`SELECT from_name, to_name, SUM(amount) v FROM settlements WHERE home_id = ?1 GROUP BY from_name, to_name`),
    /*21 */ q(`SELECT from_name, to_name, amount, date FROM settlements WHERE home_id = ?1 ORDER BY date DESC, id DESC LIMIT 1`),
    /*22 */ q(`SELECT value FROM app_config WHERE key = 'year_start_month' AND ?1 IS NOT NULL`),
  ]);
  const rows = (i: number) => (res[i].results ?? []) as Row[];
  const one = (i: number) => rows(i)[0] ?? {};

  const people = rows(0).map((r) => ({ name: String(r.display_name), share: num(r.income_share) }));
  const settings = Object.fromEntries(rows(1).map((r) => [String(r.key), String(r.value)]));

  const line = (key: string, label: string, total: number, paid: number) => ({ key, label, total, paid, toPay: total - paid });
  const bills = num(one(4).total), household = num(one(5).total);
  const expenses = [
    line("setup", "One-time setup", num(one(2).total), num(one(2).paid)),
    line("rental", "Home rental", num(one(3).total), num(one(3).paid)),
    line("bills", "Bills & utilities", bills, bills),
    line("household", "Household expenses", household, household),
    line("helpers", "Helpers", num(one(6).total), num(one(6).paid)),
  ];
  const grand = expenses.reduce((a, e) => ({ total: a.total + e.total, paid: a.paid + e.paid }), { total: 0, paid: 0 });
  const deposit = num(one(3).deposit);

  const paidMaps = { setup: byWho(rows(7)), rental: byWho(rows(8)), bills: byWho(rows(9)), household: byWho(rows(10)), helpers: byWho(rows(11)) };
  const paidBy = people.map((p) => {
    const parts = Object.fromEntries(Object.entries(paidMaps).map(([k, m]) => [k, m[p.name] ?? 0])) as Record<string, number>;
    return { name: p.name, ...parts, total: Object.values(parts).reduce((a, b) => a + b, 0) };
  });

  const committedMaps = [byWho(rows(12)), byWho(rows(13)), paidMaps.bills, paidMaps.household, byWho(rows(14))];
  const base = grand.total - deposit;
  // A settle-up counts as the payer having paid more and the receiver having paid less.
  const settled: Record<string, number> = {};
  for (const r of rows(20)) {
    settled[String(r.from_name)] = (settled[String(r.from_name)] ?? 0) + num(r.v);
    settled[String(r.to_name)] = (settled[String(r.to_name)] ?? 0) - num(r.v);
  }
  const split = people.map((p) => {
    const committed = committedMaps.reduce((a, m) => a + (m[p.name] ?? 0), 0) + (settled[p.name] ?? 0);
    const fair = Math.round(base * p.share);
    return { name: p.name, share: p.share, fairShare: fair, committed, over: committed - fair };
  });
  const shareTotal = people.reduce((a, p) => a + p.share, 0);
  const unassigned = base - split.reduce((a, s) => a + s.committed, 0);

  // Someone owes only once a person has gone over their share of the total. With more than two
  // people, everyone under their share pays the people over it (largest first) – fewest transfers.
  type Transfer = { from: string; to: string; amount: number };
  const transfers: Transfer[] = [];
  if (Math.abs(shareTotal - 1) <= 0.0001) {
    const creditors = split.filter((s) => s.over >= 1).map((s) => ({ name: s.name, left: s.over })).sort((a, b) => b.left - a.left);
    const debtors = split.filter((s) => s.over < 0).map((s) => ({ name: s.name, left: -s.over })).sort((a, b) => b.left - a.left);
    for (const c of creditors) {
      for (const d of debtors) {
        if (c.left < 1) break;
        const amt = Math.min(c.left, d.left);
        if (amt < 1) continue;
        transfers.push({ from: d.name, to: c.name, amount: Math.round(amt) });
        c.left -= amt; d.left -= amt;
      }
    }
  }
  const settlement = Math.abs(shareTotal - 1) > 0.0001
    ? { status: "bad_shares" as const, transfers }
    : transfers.length
      ? { status: "owes" as const, ...transfers[0], transfers }   // from/to/amount kept for older app versions
      : { status: "settled" as const, transfers };

  const rent = byMonth(rows(15)), billsM = byMonth(rows(16)), houseM = byMonth(rows(17)), helpM = byMonth(rows(18));
  const agreement = agreementOf(await loadTerms(db, home));
  const months = monthsOrRecent(agreement)
    .map((m) => {
      const r = { month: m, rent: rent[m] ?? 0, bills: billsM[m] ?? 0, household: houseM[m] ?? 0, helpers: helpM[m] ?? 0 };
      return { ...r, total: r.rent + r.bills + r.household + r.helpers };
    });

  return {
    agreement: agreement && { start: agreement.start, end: agreement.end },
    due: await dueFor(db, home, todayIST().slice(0, 7)),
    expenses,
    grandTotal: grand.total,
    grandPaid: grand.paid,
    grandToPay: grand.total - grand.paid,
    refundableDeposit: deposit,
    costExclDeposit: base,
    paidBy,
    fairSplit: { base, people: split, unassigned, settlement },
    monthly: months,
    setupByCategory: rows(19).map((r) => ({ category: String(r.category), cost: num(r.cost) })),
    lastSettlement: rows(21)[0] ?? null,
    yearStartMonth: Number(one(22).value ?? 4) || 4,
    period: range ? await periodSummary(db, { sql: "home_id = ?1", val: home }, range, people.map((p) => p.name)) : null,
  };
}

/**
 * What was actually spent between two dates (inclusive): by type, by person, by month, and setup by
 * category. Setup counts on its purchase date, rent / helper pay on the day paid (else its month),
 * bills and household on their date (else their month).
 */
async function periodSummary(db: D1Database, scope: { sql: string; val: number; familyOnly?: boolean }, range: { from: string; to: string }, people: string[]) {
  const { from, to } = range;
  const fromM = from.slice(0, 7), toM = to.slice(0, 7);
  const q = (sql: string) => db.prepare(sql.replaceAll("family_id = ?1", scope.sql)).bind(scope.val, from, to, fromM, toM);
  // ?1 home (or family, for family-level entries), ?2/?3 date range, ?4/?5 month range
  const none = "SELECT NULL m, NULL who, NULL cat, NULL type, 0 v WHERE ?1 IS NULL AND ?2 IS NULL AND ?3 IS NULL AND ?4 IS NULL AND ?5 IS NULL";
  const setupD = "purchase_date", rentD = "COALESCE(paid_on, from_date)";
  const billD = "COALESCE(paid_on, month || '-01')", houseD = "COALESCE(date, month || '-01')", helpD = "COALESCE(paid_on, month || '-01')";
  const res = await db.batch([
    /*0*/ scope.familyOnly ? q(none) : q(`SELECT substr(${setupD},1,7) m, bought_by who, COALESCE(category,'Other') cat, SUM(cost) v FROM setup_items
             WHERE family_id = ?1 AND status IN ('ORDERED','RECEIVED') AND ${setupD} BETWEEN ?2 AND ?3 AND ?4 IS NOT NULL AND ?5 IS NOT NULL GROUP BY 1, 2, 3`),
    /*1*/ scope.familyOnly ? q(none) : q(`SELECT substr(${rentD},1,7) m, paid_by who, type, SUM(amount_paid) v FROM rental_payments
             WHERE family_id = ?1 AND amount_paid > 0 AND ${rentD} BETWEEN ?2 AND ?3 AND ?4 IS NOT NULL AND ?5 IS NOT NULL GROUP BY 1, 2, 3`),
    /*2*/ scope.familyOnly ? q(none) : q(`SELECT substr(${billD},1,7) m, paid_by who, SUM(amount) v FROM bills
             WHERE family_id = ?1 AND ${billD} BETWEEN ?2 AND ?3 AND ?4 IS NOT NULL AND ?5 IS NOT NULL GROUP BY 1, 2`),
    /*3*/ q(`SELECT substr(${houseD},1,7) m, paid_by who, SUM(amount) v FROM household_expenses
             WHERE family_id = ?1 AND amount > 0 AND ${houseD} BETWEEN ?2 AND ?3 AND ?4 IS NOT NULL AND ?5 IS NOT NULL GROUP BY 1, 2`),
    /*4*/ scope.familyOnly ? q(none) : q(`SELECT substr(${helpD},1,7) m, paid_by who, SUM(amount_paid) v FROM helper_payments
             WHERE family_id = ?1 AND amount_paid > 0 AND ${helpD} BETWEEN ?2 AND ?3 AND ?4 IS NOT NULL AND ?5 IS NOT NULL GROUP BY 1, 2`),
  ]);
  const rows = (i: number) => (res[i].results ?? []) as Row[];
  const keys = ["setup", "rent", "bills", "household", "helpers"] as const;
  const labels = { setup: "One-time setup", rent: "Rent & deposit", bills: "Bills & utilities", household: "Household", helpers: "Helpers" };
  const totals: Record<string, number> = Object.fromEntries(keys.map((k) => [k, 0]));
  const byPerson: Record<string, Record<string, number>> = {};
  const months = monthsBetween(from, to);
  const byMonth: Record<string, Record<string, number>> = Object.fromEntries(months.map((m) => [m, Object.fromEntries(keys.map((k) => [k, 0]))]));
  const setupCats: Record<string, number> = {};
  keys.forEach((k, i) => {
    for (const r of rows(i)) {
      const v = num(r.v);
      totals[k] += v;
      const who = r.who ? String(r.who) : "Not assigned";
      (byPerson[who] ??= Object.fromEntries(keys.map((x) => [x, 0])))[k] += v;
      if (byMonth[String(r.m)]) byMonth[String(r.m)][k] += v;
      if (k === "setup") setupCats[String(r.cat)] = (setupCats[String(r.cat)] ?? 0) + v;
    }
  });
  const order = [...people, ...Object.keys(byPerson).filter((n) => !people.includes(n))];
  return {
    from, to,
    total: keys.reduce((a, k) => a + totals[k], 0),
    byType: keys.map((k) => ({ key: k, label: labels[k], amount: totals[k] })),
    byPerson: order.filter((n) => byPerson[n]).map((n) => ({ name: n, ...byPerson[n], total: keys.reduce((a, k) => a + byPerson[n][k], 0) })),
    byMonth: months.map((m) => ({ month: m, ...byMonth[m], total: keys.reduce((a, k) => a + byMonth[m][k], 0) })),
    setupByCategory: Object.entries(setupCats).sort((a, b) => b[1] - a[1]).map(([category, cost]) => ({ category, cost })),
  };
}

/**
 * The family view: family-level expenses (e.g. functions – household_expenses with no home), the
 * family's own running balance, and an overview of every home for the period.
 * The family balance splits family expenses by the family's split_mode:
 *   'homes'   → each home's family_share, then by its members' home shares
 *   'members' → each person's family_share
 */
export async function buildFamilySummary(db: D1Database, fam: number, range: { from: string; to: string } | null) {
  const [famRow, homesRes, membersRes, spentRes, paidRes, settledRes, lastRes, cfgRes] = await db.batch([
    db.prepare(`SELECT id, name, split_mode FROM families WHERE id = ?`).bind(fam),
    db.prepare(`SELECT id, name, family_share FROM homes WHERE family_id = ? ORDER BY id`).bind(fam),
    db.prepare(`SELECT u.display_name AS name, m.home_id, m.income_share, m.family_share, m.role FROM memberships m JOIN users u ON u.id = m.user_id
                WHERE m.family_id = ? ORDER BY m.home_id, m.income_share DESC`).bind(fam),
    db.prepare(`SELECT COALESCE(SUM(amount), 0) total FROM household_expenses WHERE family_id = ? AND home_id IS NULL`).bind(fam),
    db.prepare(`SELECT paid_by who, SUM(amount) v FROM household_expenses WHERE family_id = ? AND home_id IS NULL GROUP BY paid_by`).bind(fam),
    db.prepare(`SELECT from_name, to_name, SUM(amount) v FROM settlements WHERE family_id = ? AND home_id IS NULL GROUP BY from_name, to_name`).bind(fam),
    db.prepare(`SELECT from_name, to_name, amount, date FROM settlements WHERE family_id = ? AND home_id IS NULL ORDER BY date DESC, id DESC LIMIT 1`).bind(fam),
    db.prepare(`SELECT value FROM app_config WHERE key = 'year_start_month'`),
  ]);
  const f = (famRow.results[0] ?? {}) as Row;
  const homes = (homesRes.results ?? []) as Row[];
  const members = (membersRes.results ?? []) as Row[];
  const mode = String(f.split_mode ?? "homes");
  const total = num((spentRes.results[0] as Row)?.total);

  // fair share of family expenses per person
  const homeShare = Object.fromEntries(homes.map((h) => [Number(h.id), num(h.family_share)]));
  const people = members.map((m) => ({
    name: String(m.name), home: Number(m.home_id),
    share: mode === "members" ? num(m.family_share) : (homeShare[Number(m.home_id)] ?? 0) * num(m.income_share),
  }));
  const paid = byWho((paidRes.results ?? []) as Row[]);
  for (const r of (settledRes.results ?? []) as Row[]) {
    paid[String(r.from_name)] = (paid[String(r.from_name)] ?? 0) + num(r.v);
    paid[String(r.to_name)] = (paid[String(r.to_name)] ?? 0) - num(r.v);
  }
  const split = people.map((p) => {
    const fair = Math.round(total * p.share);
    const committed = paid[p.name] ?? 0;
    return { name: p.name, homeId: p.home, share: p.share, fairShare: fair, committed, over: committed - fair };
  });
  const shareTotal = people.reduce((a, p) => a + p.share, 0);
  const transfers: { from: string; to: string; amount: number }[] = [];
  if (Math.abs(shareTotal - 1) <= 0.001) {
    const cred = split.filter((x) => x.over >= 1).map((x) => ({ name: x.name, left: x.over })).sort((a, b) => b.left - a.left);
    const debt = split.filter((x) => x.over < 0).map((x) => ({ name: x.name, left: -x.over })).sort((a, b) => b.left - a.left);
    for (const c of cred) for (const d of debt) {
      if (c.left < 1) break;
      const amt = Math.min(c.left, d.left);
      if (amt < 1) continue;
      transfers.push({ from: d.name, to: c.name, amount: Math.round(amt) });
      c.left -= amt; d.left -= amt;
    }
  }
  const settlement = Math.abs(shareTotal - 1) > 0.001 ? { status: "bad_shares", transfers }
    : transfers.length ? { status: "owes", ...transfers[0], transfers } : { status: "settled", transfers };

  // each home's spending in the period (the combined overview)
  const homeCards = range ? await Promise.all(homes.map(async (h) => {
    const names = members.filter((m) => Number(m.home_id) === Number(h.id)).map((m) => String(m.name));
    const p = await periodSummary(db, { sql: "home_id = ?1", val: Number(h.id) }, range, names);
    return { id: Number(h.id), name: String(h.name), members: names, total: p.total, byType: p.byType };
  })) : [];

  const famPeriod = range ? await periodSummary(db, { sql: "family_id = ?1 AND home_id IS NULL", val: fam, familyOnly: true }, range, people.map((p) => p.name)) : null;
  if (famPeriod) famPeriod.byType = famPeriod.byType.filter((t) => t.key === "household").map((t) => ({ ...t, label: "Family expenses" }));

  return {
    family: { id: fam, name: f.name, splitMode: mode },
    homes: homes.map((h) => ({ id: Number(h.id), name: String(h.name), familyShare: num(h.family_share) })),
    familyExpensesTotal: total,
    fairSplit: { base: total, people: split, unassigned: total - split.reduce((a, x) => a + x.committed, 0), settlement },
    lastSettlement: lastRes.results[0] ?? null,
    yearStartMonth: Number((cfgRes.results[0] as Row)?.value ?? 4) || 4,
    period: famPeriod,
    homeCards,
  };
}
